#!/usr/bin/env python3
"""Change-impact and reverse-dependency analyzer for NOVA.

Inspects either uncommitted git changes, a branch diff (`--base <ref>`), or
target files before editing (`--files <path>...`) and reports:
  1. Affected layers
  2. Reverse dependents across Rust, QML, JS, Python, and HTTP routes
  3. Linked runtime configs & live services to double-check
  4. Exact verification commands to run before committing/merging
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent


def run_git(args: list[str]) -> list[str]:
    res = subprocess.run(
        ["git", "-C", str(REPO_ROOT), *args],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        return []
    return [line.strip() for line in res.stdout.splitlines() if line.strip()]


def collect_changed_files(base: str | None) -> list[str]:
    if base:
        files = run_git(["diff", "--name-only", f"{base}...HEAD"])
    else:
        files = (
            run_git(["diff", "--name-only"])
            + run_git(["diff", "--cached", "--name-only"])
            + run_git(["ls-files", "--others", "--exclude-standard"])
        )
    seen: list[str] = []
    for f in sorted(set(files)):
        seen.append(f)
    return seen


def classify_layer(rel: str) -> str:
    if rel.startswith("crates/nova-core/"):
        return "rust-core"
    if rel.startswith("crates/nova-platform/"):
        return "rust-platform"
    if rel.startswith("crates/nova-voice/"):
        return "rust-voice"
    if rel.startswith("crates/nova-hook/"):
        return "rust-hook"
    if rel.startswith("crates/nova-daemon/"):
        return "rust-daemon"
    if rel.startswith("native/nova-sysmon/"):
        return "c-sysmon"
    if rel.startswith("shell/config/"):
        return "qml-config"
    if rel.startswith("shell/components/"):
        return "qml-component"
    if rel.startswith("shell/services/"):
        return "qml-service"
    if rel.startswith("shell/modules/"):
        return "qml-module"
    if rel.startswith("shell/utils/"):
        return "js-util"
    if rel.startswith("shell/scripts/") or rel.startswith("scripts/"):
        return "script"
    if rel.startswith("tests/"):
        return "tests"
    if rel.startswith("docs/"):
        return "docs"
    if rel in ("Cargo.toml", "Cargo.lock", "Makefile", "install.sh", "README.md", "AGENTS.md") or rel.startswith(("packaging/", "systemd/", ".github/")):
        return "packaging/ci"
    return "other"


def iter_source_files(exts: tuple[str, ...]) -> list[tuple[str, str]]:
    out: list[tuple[str, str]] = []
    for root_name in ("shell", "crates", "tests", "scripts"):
        root = REPO_ROOT / root_name
        if not root.exists():
            continue
        for p in root.rglob("*"):
            if not p.is_file() or "__pycache__" in p.parts:
                continue
            if p.suffix not in exts:
                continue
            rel = p.relative_to(REPO_ROOT).as_posix()
            try:
                out.append((rel, p.read_text(encoding="utf-8", errors="ignore")))
            except OSError:
                continue
    return out


def extract_api_routes(rel: str) -> list[str]:
    p = REPO_ROOT / rel
    if not p.is_file():
        return []
    text = p.read_text(encoding="utf-8", errors="ignore")
    stem = p.stem
    routes = set()
    # Look for route literals in server/mod.rs referencing this submodule's handlers
    if stem == "mod":
        for m in re.finditer(r'\.route\(\s*"([^"]+)"', text):
            routes.add("/api" + m.group(1) if m.group(1) != "/ws" else "/ws")
    else:
        server_mod = REPO_ROOT / "crates/nova-daemon/src/server/mod.rs"
        if server_mod.is_file():
            mod_text = server_mod.read_text(encoding="utf-8", errors="ignore")
            pat = re.compile(rf'\.route\(\s*"([^"]+)"[^;]*\b{re.escape(stem)}::')
            for m in pat.finditer(mod_text):
                routes.add("/api" + m.group(1))
    return sorted(routes)


def main() -> int:
    parser = argparse.ArgumentParser(description="NOVA change-impact & dependency checker")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--base", help="Compare <base>...HEAD instead of working tree")
    group.add_argument("--files", nargs="+", help="Pre-edit mode: inspect specific repo-relative paths")
    args = parser.parse_args()

    if args.files:
        files = sorted({f.lstrip("./").replace("\\", "/") for f in args.files})
        mode_label = "pre-edit target files"
    elif args.base:
        files = collect_changed_files(args.base)
        mode_label = f"diff {args.base}...HEAD"
    else:
        files = collect_changed_files(None)
        mode_label = "working tree changes"

    if not files:
        print(f"NOVA Impact ({mode_label}): no changed files.")
        return 0

    layers: dict[str, list[str]] = {}
    for f in files:
        layers.setdefault(classify_layer(f), []).append(f)

    print(f"=== NOVA Impact Report ({mode_label}, {len(files)} file(s)) ===")
    for layer in sorted(layers):
        print(f"  [{layer}] " + ", ".join(layers[layer]))

    # Scan repository once for reverse dependency checks
    need_qml_scan = any(
        k in layers for k in ("qml-service", "qml-config", "qml-component", "js-util", "script", "rust-daemon")
    )
    all_sources = iter_source_files((".qml", ".js", ".rs", ".py", ".sh")) if need_qml_scan else []

    reverse_deps: list[tuple[str, list[str]]] = []
    for f in files:
        p = Path(f)
        deps: list[str] = []
        if f.startswith(("shell/services/", "shell/config/")) and p.suffix == ".qml" and p.stem not in ("ShellCoordinator", "IslandIpc") and not p.stem.startswith("Ipc"):
            pat = re.compile(rf"\b{re.escape(p.stem)}\.")
            deps = [rel for rel, txt in all_sources if rel != f and rel.endswith((".qml", ".js")) and pat.search(txt)]
        elif f.startswith("shell/services/") and p.suffix == ".qml" and p.stem.startswith("Ipc"):
            pat = re.compile(rf"\b{re.escape(p.stem)}\b")
            deps = [rel for rel, txt in all_sources if rel != f and rel.endswith(".qml") and pat.search(txt)]
        elif f.startswith("shell/components/") and p.suffix == ".qml":
            pat = re.compile(rf"\b{re.escape(p.stem)}\b")
            deps = [rel for rel, txt in all_sources if rel != f and rel.endswith(".qml") and pat.search(txt)]
        elif p.suffix == ".js" and not f.startswith("tests/"):
            deps = [rel for rel, txt in all_sources if rel != f and p.name in txt]
        elif f.startswith("shell/scripts/") and p.suffix == ".py":
            deps = [rel for rel, txt in all_sources if rel != f and p.name in txt]
        elif f.startswith("crates/nova-core/"):
            deps = ["crates/nova-daemon/", "crates/nova-hook/"]
        elif f.startswith(("crates/nova-platform/", "crates/nova-voice/")):
            deps = ["crates/nova-daemon/"]
        elif f.startswith("crates/nova-daemon/src/chat/voice/live_tools/"):
            deps = [
                "crates/nova-daemon/src/chat/voice/live_tools/schema.rs",
                "crates/nova-daemon/src/chat/voice/live_tools/mod.rs",
                "crates/nova-daemon/src/chat/tools.rs",
                "crates/nova-daemon/src/chat/voice/tests.rs",
            ]
        elif f.startswith("crates/nova-daemon/src/server/") and p.suffix == ".rs" and p.name != "tests.rs":
            routes = extract_api_routes(f)
            if routes:
                matched = set()
                for route in routes:
                    # Match exact route or prefix before parameter/wildcard
                    prefix = route.split("?")[0]
                    for rel, txt in all_sources:
                        if rel.endswith((".qml", ".js", ".py", ".sh")) and prefix in txt:
                            matched.add(rel)
                deps = sorted(matched)
        elif f.startswith("native/nova-sysmon/"):
            deps = ["shell/scripts/nova-sysmon", "shell/services/TaskMonitor.qml", "Makefile"]

        deps = [d for d in deps if d != f]
        if deps:
            reverse_deps.append((f, deps))

    print("\n--- Reverse Dependents ---")
    if not reverse_deps:
        print("  (none detected)")
    else:
        for src, deps in reverse_deps:
            shown = ", ".join(deps[:10])
            extra = f" (+{len(deps) - 10} more)" if len(deps) > 10 else ""
            print(f"  {src} -> {shown}{extra}")

    # Rule-based runtime configs & live services warnings
    configs: list[str] = []
    def has_match(substrs: tuple[str, ...]) -> bool:
        return any(any(s in f for s in substrs) for f in files)

    if has_match(("chat/voice/live.rs", "chat/pool.rs", "nova-voice/src/audio_io.rs", "VoiceService.qml")):
        configs.append("Check ~/.config/nova/voice.json (bargeInRms/bargeInFrames), ~/.config/pipewire/pipewire.conf.d/60-nova-voice-clean.conf, and Live mid-talk steering.")
    if has_match(("shell/config/Config.qml", "shell/config/ConfigLoader.js", "shell.example.json")):
        configs.append("Check ~/.config/nova/shell.json compatibility and shell/config/shell.example.json defaults.")
    if has_match(("server/mod.rs", "systemd/nova-daemon.service")):
        configs.append("Check ~/.config/systemd/user/nova-daemon.service (daemon-reload), packaging/PKGBUILD sync, and <1s `systemctl --user restart nova-daemon.service`.")
    if has_match(("HyprlandFocusController.qml", "WorkspaceOverviewWindow.qml", "CaptureOverlayWindow.qml", "CaptureAnnotateWindow.qml", "CaptureService.qml")):
        configs.append("Verify Hyprland focus release (no workspace snap-back on Super+1..9/Esc) and Capture shortcuts.")
    if has_match(("Cargo.toml", "packaging/PKGBUILD", "NovaSettingsWindow.qml")):
        configs.append("Verify version matches across Cargo.toml, Cargo.lock, packaging/PKGBUILD, README.md, NovaSettingsWindow.qml, and docs/wiki/changelog.md.")
    if has_match(("native/nova-sysmon/", "TaskMonitor.qml", "MonitorHistory.js", "monitor_store.rs")):
        configs.append("Check nova-sysmon NDJSON contract and Monitor tab overview/focus/NVMe SMART views.")
    if has_match(("nova-core/src/models/hook.rs", "crates/nova-hook/")):
        configs.append("Check nova-hook <-> POST /api/hook camelCase serde contract and fail-open behavior.")

    print("\n--- Runtime Configs & Linked Behaviors to Check ---")
    if not configs:
        print("  (no special runtime config warnings)")
    else:
        for c in configs:
            print(f"  - {c}")

    # Required verification commands
    cmds: list[str] = []
    if any(k.startswith("rust-") for k in layers):
        cmds.extend([
            "CARGO_BUILD_JOBS=6 cargo fmt --all -- --check",
            "CARGO_BUILD_JOBS=6 cargo clippy --workspace --all-targets -- -D warnings",
            "CARGO_BUILD_JOBS=6 cargo test --workspace",
            "CARGO_BUILD_JOBS=6 make install-bins && systemctl --user restart nova-daemon.service && systemctl --user is-active nova-daemon.service",
        ])
    if "c-sysmon" in layers:
        cmds.append("make build-sysmon check-binary test-sysmon")
    qml_files = [f for f in files if f.endswith(".qml") and (REPO_ROOT / f).is_file()]
    if qml_files:
        cmds.append("qmllint " + " ".join(qml_files))
    if any(k in layers for k in ("qml-config", "qml-component", "qml-service", "qml-module", "js-util", "tests", "script")):
        cmds.append("make lint test-js")
    elif "packaging/ci" in layers or "docs" in layers:
        cmds.append("make lint")
    if has_match(("packaging/", "install.sh", "systemd/", ".github/workflows/")):
        cmds.append("./install.sh --dry-run")
    if qml_files:
        cmds.append("qs -c nova ipc call island state >/dev/null && echo 'IPC OK'")

    print("\n--- Required Verification Gates ---")
    for cmd in dict.fromkeys(cmds):
        print(f"  $ {cmd}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
