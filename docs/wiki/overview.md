# NOVA Overview

NOVA (`v0.5.1`) is a lightweight Linux desktop companion, Dynamic Island, and voice/agent assistant built for **Arch Linux + Hyprland**.

## Core Mission

- Give the user one fast, keyboard-first surface (the Dynamic Island / notch) for search, coding agents, chat, system controls, hardware monitoring, focus timing, and clipboard history.
- Keep desktop overhead tiny: pure-Rust daemon (`nova-daemon`), hardened C telemetry (`nova-sysmon`), lazy-loaded QML UI, and zero heavy webview/Electron/Tauri runtime.
- Evolve cleanly into a real self-aware assistant: **Phase 1** (self-wiki + live git digest, done) -> **Phase 2** (full Notch control bus + 5 grouped voice tools, done) -> **Phase 3** (unified Voice + Chat tool engine, done) -> **Phase 4** (app adapters & closed-loop computer use, done in `v0.3.0`–`v0.3.1`).

## Tech Stack

- **Shell UI (`shell/`):** Quickshell (Qt 6 QML + pure-JS helpers), linked from `~/.config/quickshell/nova`. Theme uses airy borderless Catppuccin Mocha frosted glass (`Theme.qml`).
- **Daemon (`crates/nova-daemon/`):** Pure Rust (Tokio + Axum) listening exclusively on `http://127.0.0.1:47920`.
- **Hook Relay (`crates/nova-hook/`):** Fast fail-open hook binary forwarding coding-agent events to `nova-daemon`.
- **System Monitor (`shell/scripts/sysmon/`):** Modular C helper (`nova-sysmon`) compiled with `-fstack-protector-strong`, `-D_FORTIFY_SOURCE=3`, `PIE`, Full `RELRO`/`BIND_NOW`, and `NX`.
- **Optional Helper (`shell/scripts/nova-sysmon-extra.py`):** Lazy on-demand Python helper for Inspector 2.0 (`proc-details`), rootless UDisks2 NVMe SMART (`nvme-smart`), and CPU affinity (`set-affinity`).

## User Configuration

- Default config works out of the box.
- Optional overrides live at `~/.config/nova/shell.json` (template at `shell/config/shell.example.json`), validated by `ConfigLoader.js` and live-reloaded via `FileView`.
- Runtime data lives under `~/.local/share/nova/` (`ipc.token`, `calendar.json`, `monitor_history.json`, `voice_modes.json`, chat/memory stores).
