# NOVA

A modular Linux desktop companion and Dynamic Island built for **Arch Linux + Hyprland** with **Quickshell (QML/JS)**, a **pure Rust** headless backend (`nova-daemon` + `nova-hook`), and a hardened C system monitor (`nova-sysmon`).

## Repository Layout

```text
NOVA/
├── Cargo.toml                  # Pure Rust workspace
├── Makefile                    # Unified build, lint, link & smoke commands
├── crates/
│   ├── nova-daemon/            # Tokio + Axum headless daemon (port 47920)
│   └── nova-hook/              # Fast fail-open hook relay for coding agents
├── shell/                      # Quickshell UI (symlinked from ~/.config/quickshell/nova)
│   ├── shell.qml
│   ├── config/
│   ├── services/
│   ├── modules/
│   └── scripts/                # nova-sysmon.c and helper scripts
├── scripts/                    # CLI helpers (nova-voice, nova-voice-demo)
└── systemd/
    └── nova-daemon.service     # Portable systemd user unit template
```

## Quick Commands

```bash
make build-sysmon    # Compile hardened shell/scripts/nova-sysmon
make check-binary    # Verify PIE, Full RELRO, and NX on nova-sysmon
make check-daemon    # cargo check --workspace
make test-daemon     # cargo test --workspace
make build-daemon    # cargo build --release --workspace
make dev-link        # Symlink ~/.config/quickshell/nova -> ./shell
make install-bins    # Install release nova-daemon & nova-hook to ~/.local/share/nova/bin
make lint            # Run Python/Bash syntax checks, clutter check & health metrics
make smoke           # Validate sysmon JSON, symlink target & live Quickshell IPC
```

## Setup

1. Build binaries: `make all`
2. Link Quickshell config: `make dev-link`
3. Install daemon binaries: `make install-bins`
4. Copy `systemd/nova-daemon.service` to `~/.config/systemd/user/` and enable with `systemctl --user enable --now nova-daemon.service`
5. Launch shell: `qs -c nova -n -d`
