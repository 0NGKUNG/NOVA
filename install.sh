#!/usr/bin/env bash
# Portable installer for NOVA Desktop Shell (Arch Linux + Hyprland + Quickshell).
# Safe to re-run: installs binaries atomically and never overwrites an existing
# user shell.json or non-symlink Quickshell directory.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="$HOME"
SKIP_BUILD=0
SKIP_SERVICE=0
INIT_CONFIG=0
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: ./install.sh [options]

Options:
  --prefix <dir>   Install under <dir> instead of $HOME (useful for staging/testing)
  --skip-build     Reuse existing compiled nova-sysmon, nova-daemon, and nova-hook
  --skip-service   Install systemd user unit without running systemctl --user
  --init-config    Copy shell/config/shell.example.json if shell.json does not exist
  --dry-run        Print planned actions without writing files
  -h, --help       Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --prefix)
            [[ $# -ge 2 ]] || { echo "ERROR: --prefix requires a directory path" >&2; exit 1; }
            PREFIX="$2"
            shift 2
            ;;
        --skip-build)   SKIP_BUILD=1; shift ;;
        --skip-service) SKIP_SERVICE=1; shift ;;
        --init-config)  INIT_CONFIG=1; shift ;;
        --dry-run)      DRY_RUN=1; shift ;;
        -h|--help)      usage; exit 0 ;;
        *)
            echo "ERROR: Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

# Resolve target XDG directories cleanly under PREFIX
BIN_DIR="$PREFIX/.local/share/nova/bin"
if [[ "$PREFIX" == "$HOME" && -n "${XDG_CONFIG_HOME:-}" ]]; then
    CFG_DIR="$XDG_CONFIG_HOME"
else
    CFG_DIR="$PREFIX/.config"
fi
QS_LINK="$CFG_DIR/quickshell/nova"
UNIT_DIR="$CFG_DIR/systemd/user"
USER_CFG="$CFG_DIR/nova/shell.json"

run() {
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "[dry-run] $*"
    else
        "$@"
    fi
}

# 1. Check required and optional host tools
echo "=== Checking dependencies ==="
REQUIRED=(gcc cargo python3 curl qs readelf)
MISSING=()
for tool in "${REQUIRED[@]}"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        MISSING+=("$tool")
    fi
done
if [[ ${#MISSING[@]} -gt 0 ]]; then
    echo "WARNING: Missing required tool(s): ${MISSING[*]}" >&2
    if [[ "$SKIP_BUILD" -eq 0 && "$DRY_RUN" -eq 0 ]]; then
        echo "Install the missing tool(s) and re-run ./install.sh" >&2
        exit 1
    fi
fi

OPTIONAL=(wpctl brightnessctl nmcli bluetoothctl pactl ffmpeg notify-send hyprctl)
MISSING_OPT=()
for tool in "${OPTIONAL[@]}"; do
    command -v "$tool" >/dev/null 2>&1 || MISSING_OPT+=("$tool")
done
if [[ ${#MISSING_OPT[@]} -gt 0 ]]; then
    echo "Note: Optional tool(s) not found (features will degrade gracefully): ${MISSING_OPT[*]}"
fi

# 2. Build hardened C sysmon & release Rust daemon/hook binaries
if [[ "$SKIP_BUILD" -eq 0 ]]; then
    echo "=== Building NOVA binaries ==="
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "[dry-run] make -C \"$REPO_DIR\" build-sysmon check-binary build-daemon"
    else
        make -C "$REPO_DIR" build-sysmon check-binary build-daemon
    fi
else
    echo "=== Skipping build (--skip-build) ==="
fi

# 3. Atomically install nova-daemon, nova-hook, nova CLI & nova-voice helper
echo "=== Installing binaries to $BIN_DIR ==="
for bin in nova-daemon nova-hook nova; do
    src="$REPO_DIR/target/release/$bin"
    if [[ "$DRY_RUN" -eq 0 && ! -f "$src" ]]; then
        echo "ERROR: Missing built binary: $src (run without --skip-build)" >&2
        exit 1
    fi
    run mkdir -p "$BIN_DIR"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "[dry-run] install -m 0755 \"$src\" \"$BIN_DIR/$bin\""
    else
        install -m 0755 "$src" "$BIN_DIR/$bin.new"
        mv -f "$BIN_DIR/$bin.new" "$BIN_DIR/$bin"
    fi
done
VOICE_SRC="$REPO_DIR/scripts/nova-voice"
if [[ -f "$VOICE_SRC" ]]; then
    run mkdir -p "$BIN_DIR"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "[dry-run] install -m 0755 \"$VOICE_SRC\" \"$BIN_DIR/nova-voice\""
    else
        install -m 0755 "$VOICE_SRC" "$BIN_DIR/nova-voice.new"
        mv -f "$BIN_DIR/nova-voice.new" "$BIN_DIR/nova-voice"
    fi
fi
LOCK_SRC="$REPO_DIR/shell/scripts/nova-lock"
if [[ -f "$LOCK_SRC" ]]; then
    run mkdir -p "$BIN_DIR"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "[dry-run] install -m 0755 \"$LOCK_SRC\" \"$BIN_DIR/nova-lock\""
    else
        install -m 0755 "$LOCK_SRC" "$BIN_DIR/nova-lock.new"
        mv -f "$BIN_DIR/nova-lock.new" "$BIN_DIR/nova-lock"
    fi
fi
run mkdir -p "$PREFIX/.local/bin"
run ln -sfn "$BIN_DIR/nova" "$PREFIX/.local/bin/nova"

# 3b. Seed bundled Hey Nova v2 wake-word model (never overwrites user files or personal verifier)
WAKEWORD_SRC="$REPO_DIR/shell/assets/wakeword"
WAKEWORD_DST="$PREFIX/.local/share/nova/wakeword"
if [[ -d "$WAKEWORD_SRC" ]]; then
    echo "=== Seeding wake-word model to $WAKEWORD_DST ==="
    run mkdir -p "$WAKEWORD_DST"
    for f in hey_nova.onnx hey_nova.onnx.data; do
        if [[ -f "$WAKEWORD_SRC/$f" && ! -e "$WAKEWORD_DST/$f" ]]; then
            if [[ "$DRY_RUN" -eq 1 ]]; then
                echo "[dry-run] install -m 0644 \"$WAKEWORD_SRC/$f\" \"$WAKEWORD_DST/$f\""
            else
                install -m 0644 "$WAKEWORD_SRC/$f" "$WAKEWORD_DST/$f"
            fi
        fi
    done
fi

# 4. Link Quickshell configuration safely
echo "=== Linking Quickshell config: $QS_LINK -> $REPO_DIR/shell ==="
if [[ -e "$QS_LINK" && ! -L "$QS_LINK" ]]; then
    echo "ERROR: $QS_LINK exists and is not a symlink. Move it away first." >&2
    exit 1
fi
run mkdir -p "$(dirname "$QS_LINK")"
run ln -sfn "$REPO_DIR/shell" "$QS_LINK"

# 5. Install systemd user service unit
echo "=== Installing systemd user unit to $UNIT_DIR ==="
run mkdir -p "$UNIT_DIR"
if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$PREFIX" != "$HOME" ]]; then
        echo "[dry-run] install -m 0644 (ExecStart=$BIN_DIR/nova-daemon) \"$REPO_DIR/systemd/nova-daemon.service\" \"$UNIT_DIR/nova-daemon.service\""
    else
        echo "[dry-run] install -m 0644 \"$REPO_DIR/systemd/nova-daemon.service\" \"$UNIT_DIR/nova-daemon.service\""
    fi
elif [[ "$PREFIX" != "$HOME" ]]; then
    sed "s|%h/.local/share/nova/bin/nova-daemon|$BIN_DIR/nova-daemon|g" \
        "$REPO_DIR/systemd/nova-daemon.service" > "$UNIT_DIR/nova-daemon.service"
    chmod 644 "$UNIT_DIR/nova-daemon.service"
else
    install -m 0644 "$REPO_DIR/systemd/nova-daemon.service" "$UNIT_DIR/nova-daemon.service"
fi

if [[ "$SKIP_SERVICE" -eq 0 ]]; then
    echo "=== Enabling nova-daemon.service ==="
    if command -v systemctl >/dev/null 2>&1; then
        run systemctl --user daemon-reload
        run systemctl --user enable --now nova-daemon.service
    else
        echo "Note: systemctl not found; skipping service activation."
    fi
else
    echo "=== Skipping systemctl activation (--skip-service) ==="
fi

# 6. Optional starter user config (never overwrites existing file)
if [[ "$INIT_CONFIG" -eq 1 ]]; then
    echo "=== Initializing optional user config ==="
    if [[ -e "$USER_CFG" ]]; then
        echo "Keeping existing $USER_CFG"
    else
        run mkdir -p "$(dirname "$USER_CFG")"
        if [[ "$DRY_RUN" -eq 1 ]]; then
            echo "[dry-run] install -m 0644 \"$REPO_DIR/shell/config/shell.example.json\" \"$USER_CFG\""
        else
            install -m 0644 "$REPO_DIR/shell/config/shell.example.json" "$USER_CFG"
        fi
    fi
fi

echo "=== Done! Launch NOVA Shell with: qs -c nova -n -d ==="
