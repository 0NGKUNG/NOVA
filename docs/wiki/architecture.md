# NOVA Architecture

NOVA separates presentation (Quickshell QML/JS), orchestration & persistence (Rust `nova-daemon`), and low-level telemetry (C `nova-sysmon`) behind narrow loopback/stdio interfaces.

## Repository Layout

- `crates/nova-daemon/` — Tokio + Axum headless daemon (`127.0.0.1:47920`), ACP agent orchestration, chat providers, Gemini Live voice, `monitor_store.rs`, `knowledge.rs`, and HTTP/WebSocket API.
- `crates/nova-hook/` — Lightweight hook binary invoked by coding agents (fails open so agents never block).
- `shell/` — Quickshell configuration (`shell.qml`, `config/`, `components/`, `services/`, `modules/bar/`, `modules/island/`, `utils/`, `scripts/`).
- `docs/wiki/` — Structured self-knowledge wiki queried by `nova_knowledge` and `GET /api/knowledge`.
- `tests/js/` — Dual-runtime pure-JS test suite shared by `qml6` (Qt 6 V4) and `node` (CI).
- `systemd/` & `packaging/` — User systemd unit and Arch `PKGBUILD` recipe (`nova-shell`).

## Data & IPC Flow

- **Quickshell <-> Daemon:** `DaemonClient.qml` connects to `http://127.0.0.1:47920` using `X-Nova-Token` (read from `~/.local/share/nova/ipc.token`). Events stream over compact NDJSON SSE.
- **Hyprland / Voice <-> Notch:** `qs -c nova ipc call island <cmd>` invokes `IslandIpc.qml` (`toggle`, `open`, `close`, `step`, `state`, `snapshot`, `osd`, `topbar`, `focus`, `prompt`).
- **Quickshell <-> `nova-sysmon`:** `TaskMonitor.qml` communicates over stdin/stdout NDJSON (`STATIC`, `QUICK`, `SAMPLE`, `SAMPLE_NOGPU`, `QUIT`).

## Performance & Memory Invariants

- **Idle `nova-sysmon`:** Sends lightweight `QUICK` every 3s when Monitor tab is closed (<0.5ms, ~0% CPU, ~328 kB PSS), keeping 60-point graphs warm on open; stops cleanly during fullscreen games.
- **Lazy Tab Loading:** `NovaIsland.qml` loads tab QML asynchronously and evicts idle tabs 60s after collapse (preserving live Agent/streaming Chat sessions). Dynamic fallback heights match empty `Agent`/`Chat` input-only state.
- **Audio Visualizer:** `nova-viz.py` runs at 30 FPS / 2048 FFT with PipeWire-safe latency to prevent xruns.
- **Self-Knowledge Cache:** `knowledge.rs` caches `docs/wiki/` + latest git commits for 60s in memory — zero background timers and zero file watchers.
- **Desktop & App Tools (`desktop-and-apps` wiki):** 100% on-demand — `hyprctl`/`grim`, pure-Rust `mozLz40\0` Zen tab decoding, immutable read-only SQLite, `fd`/`rg`/`pdftotext`, `playerctl`, and guarded `computer_use` (`wtype`/`ydotool` + `ApprovalWaiter::LocalConfirm` + `/api/computer-use/stop` kill switch) execute on Tokio's blocking pool only when called.

## Security & Quality Gates

- Loopback-only HTTP bind (`127.0.0.1:47920`), constant-time token comparison, and strict `Origin` checks.
- Strict `make lint` gates (**0/0/0/0**): zero hardcoded hex outside `Theme.qml`, zero hardcoded user home paths, zero `Process {}` inside `shell/modules/`, zero `new Function` calls.
- CI verifies `cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo test --workspace`, `nova-sysmon` hardening (`PIE`, `GNU_RELRO`, `BIND_NOW`, `NX`), NDJSON protocol test, and JS unit tests.
