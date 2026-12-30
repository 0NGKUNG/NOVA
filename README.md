# NOVA `v0.20.1`

A modular Linux desktop companion and Dynamic Island built for **Arch Linux + Hyprland** with **Quickshell (QML/JS)**, a **pure Rust** headless backend (`nova-daemon` + `nova-hook`), and a hardened C system monitor (`nova-sysmon`).

## Highlights

- **Unified Dynamic Island (7 Tabs):** `Search`, `Agent`, `Chat`, `System`, `Tasks`, `Focus`, and `Clip` — plus an optional flush `TopBar` (`qs -c nova ipc call island topbar`).
- **Domain-Isolated QML Architecture:** Zero legacy god-facades; UI talks directly to focused singletons (`DaemonClient`, `MissionControlService`, `AgentService`, `AgyAuthUsageService`, `ChatService`, `VoiceService`, `FocusService`, `CalendarService`, `DesktopService`, `AudioService`, `NetworkService`, `BluetoothService`, `PowerDisplayService`, `NotifService`).
- **Modular Pure-Rust Backend:** Tokio + Axum loopback daemon (`127.0.0.1:47920`) with constant-time `X-Nova-Token` / `Bearer` auth, strict Origin checking, compact NDJSON event streaming, ACP agent orchestration, and a fail-open hook relay (`nova-hook`).
- **Hardened C Telemetry Helper:** Modular `nova-sysmon` compiled with `-fstack-protector-strong`, `-D_FORTIFY_SOURCE=3`, `PIE`, Full `RELRO`/`BIND_NOW`, and non-executable stack (`NX`).
- **Portable Hardware Config:** Optional live-reloaded `~/.config/nova/shell.json` override with strict bounds clamping, loopback-only daemon guard, and Catppuccin Mocha accent presets.
- **Automated Quality Gates:** CI enforces `cargo fmt --check`, zero-warning `cargo clippy -- -D warnings`, Rust unit + integration tests, hardened binary checks, strict **0/0/0/0** QML/JS lint gates, `nova-sysmon` NDJSON protocol verification, dual-runtime JS/QML test suites (`qml6` & `node`), and a full 11-stage stress, performance, security, resilience & isolated 3-tier lock suite (`make stress`).

## Repository Layout

```text
NOVA/
├── Cargo.toml                  # Pure Rust workspace (v0.20.1)
├── Makefile                    # Unified build, lint, test, link & smoke targets
├── install.sh                  # Portable, idempotent installer script
├── packaging/
│   └── PKGBUILD                # Arch Linux package recipe (nova-shell)
├── crates/
│   ├── nova-core/              # Shared models, XDG/atomic fs utils, knowledge & monitor store
│   ├── nova-platform/          # Host capabilities, Wayland helpers & Hyprland adapter
│   ├── nova-voice/             # Shared voice modes and audio I/O primitives
│   ├── nova-daemon/            # Tokio + Axum headless daemon (port 47920)
│   ├── nova-hook/              # Fast fail-open hook relay for coding agents
│   └── nova-cli/               # Unified `nova` CLI (doctor, status, record, test, theme)
├── native/
│   └── nova-sysmon/            # Hardened modular C system monitor (NDJSON)
├── docs/
│   └── wiki/                   # Self-knowledge wiki & production roadmap
├── shell/                      # Quickshell UI (linked from ~/.config/quickshell/nova)
│   ├── shell.qml
│   ├── config/                 # Config.qml, ConfigLoader.js, Theme.qml, Icons.qml, shell.example.json
│   ├── components/             # Reusable glass, focus & scroll primitives
│   ├── services/               # Domain singletons (FileView-backed)
│   ├── modules/                # bar/, island/, capture/, overview/, and settings/
│   ├── utils/                  # Pure-JS helpers (MathEval, CalendarLogic, OverviewLogic, Formatters)
│   └── scripts/                # Compiled nova-sysmon + Python helpers
├── tests/
│   └── js/                     # Shared Qt 6 V4 & Node.js unit test suite
├── scripts/                    # CLI helpers (nova-voice, nova-voice-demo)
└── systemd/
    └── nova-daemon.service     # Portable systemd user unit template
```

## Quick Install

### Option A: Portable Installer (Recommended)

```bash
./install.sh --init-config
qs -c nova -n -d
```

Useful flags:

- `--prefix <dir>` — stage installation under `<dir>` instead of `$HOME`
- `--skip-build` — reuse pre-built binaries in `target/release/` and `shell/scripts/nova-sysmon`
- `--skip-service` — install the systemd unit without invoking `systemctl --user`
- `--init-config` — copy `shell/config/shell.example.json` to `~/.config/nova/shell.json` if absent
- `--dry-run` — preview actions without modifying files

### Option B: Manual Setup

1. Build binaries: `make all check-binary`
2. Link Quickshell config: `make dev-link`
3. Install daemon binaries: `make install-bins`
4. Copy `systemd/nova-daemon.service` to `~/.config/systemd/user/` and run `systemctl --user enable --now nova-daemon.service`
5. Launch shell: `qs -c nova -n -d`

### Option C: Arch Linux Package

An Arch package recipe is provided at [packaging/PKGBUILD](packaging/PKGBUILD). To install system-wide from a tagged release tarball:

```bash
cd packaging
makepkg -si
ln -sfn /usr/share/nova/shell ~/.config/quickshell/nova
systemctl --user enable --now nova-daemon.service
```

## User Configuration

NOVA works out of the box with zero configuration. To override defaults (monitor name/modes/scale, terminal binary, volume/brightness steps, accent preset, fonts, or `enableTopBar`), create `~/.config/nova/shell.json`:

```bash
mkdir -p ~/.config/nova && cp shell/config/shell.example.json ~/.config/nova/shell.json
```

Changes are validated by `ConfigLoader.js` and live-reloaded automatically via `FileView`. Supported `accentPreset` values: `blue`, `mauve`, `lavender`, `teal`, `cyan`, `green`, `peach`, `pink`, `yellow`, `red`.

## Development & Verification

```bash
make build-sysmon    # Compile hardened shell/scripts/nova-sysmon
make check-binary    # Verify PIE, Full RELRO, BIND_NOW, and NX
make test-sysmon     # Run 5-command NDJSON protocol verification
make test-js         # Run pure-JS unit test suite (qml6 or node)
make lint            # Python/Bash syntax, no .bak clutter, strict 0/0/0/0 health gates
make test-daemon     # cargo test --workspace (unit + HTTP/NDJSON/calendar integration tests)
make smoke           # Validate sysmon JSON, symlink target & live Quickshell IPC
make install-bins    # Atomically install release nova-daemon, nova-hook & nova CLI
nova doctor          # 10-point live health, safety, PipeWire, VA-API & Wake Word audit
nova status          # Live daemon, shell, audio, theme, wake-word & recorder summary
nova record start    # Native VA-API H.264/HEVC MP4 + PipeWire AAC recording (`nova record stop`)

# Rust formatting & strict lint (matches CI)
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
```

## Security Model

- `nova-daemon` binds exclusively to `127.0.0.1:47920`.
- Protected endpoints require a constant-time match on `X-Nova-Token` or `Authorization: Bearer <token>`; browser requests from untrusted `Origin` headers are rejected with `403 Forbidden`.
- `ConfigLoader.js` rejects non-loopback `daemonBaseUrl` overrides and clamps numeric/mode fields safely.
- `shell/scripts/nova-sysmon` is built with full binary hardening flags (`PIE`, `GNU_RELRO`, `BIND_NOW`, `NX`, stack protector, `_FORTIFY_SOURCE=3`).
