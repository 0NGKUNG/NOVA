# NOVA Architecture

NOVA separates presentation (Quickshell QML/JS), orchestration & persistence (Rust `nova-daemon`), and low-level telemetry (C `nova-sysmon`) behind narrow loopback/stdio interfaces.

## Repository Layout

- `crates/nova-core/` — Shared models, filesystem/XDG helpers (`0600` secret writes, legacy migration), risk classification, wiki knowledge, and `monitor_store.rs`.
- `crates/nova-platform/` — Host capability probing (`HostCapabilities`), binary resolution, `CompositorAdapter` (`HyprlandAdapter` supporting both `hyprland.lua` and `hyprland.conf`), and native C99/Rust VA-API H.264/HEVC + MP4/AAC encoder (`vaapi.rs`, `native/nova_vaapi.c`).
- `crates/nova-voice/` — Shared voice modes, native C99/Rust `libpipewire` PCM streaming & graph routing, real-time 24-band stereo `rustfft` visualizer, and in-process `ort` ONNX wake word (`hey_nova.onnx` + Silero VAD + linear verifier).
- `crates/nova-daemon/` — Tokio + Axum headless daemon (`127.0.0.1:47920`), ACP agent orchestration, chat providers, Gemini Live voice, and HTTP/WebSocket API (incl. `GET /api/system/capabilities`).
- `crates/nova-hook/` — Lightweight hook binary invoked by coding agents (fails open so agents never block).
- `crates/nova-cli/` — Unified `nova` CLI (`doctor`, `status`, `capture`, `record`, `lock`, `overview`, `wallpaper`, `theme`, `wakeword`, `logs`, `reload`, `test`).
- `native/nova-sysmon/` — Hardened C system telemetry helper (NDJSON over stdin/stdout).
- `shell/` — Quickshell configuration (`shell.qml`, `config/`, `components/`, `services/`, `modules/{bar,island,capture,overview,settings}/`, `utils/`, `scripts/`, `assets/wakeword/`).
- `docs/wiki/` — Structured self-knowledge wiki queried by `nova_knowledge` and `GET /api/knowledge`.
- `tests/js/` — Dual-runtime pure-JS test suite shared by `qml6` (Qt 6 V4) and `node` (CI).
- `systemd/` & `packaging/` — User systemd unit and Arch `PKGBUILD` recipe (`nova-shell`).

## XDG Storage Split

- **User config (`$XDG_CONFIG_HOME/nova/`, default `~/.config/nova/`):** `gemini_pool.json` (`0600`), `chat_secrets.json` (`0600`), and `voice.json`. Legacy files in `~/.local/share/nova/` are auto-migrated on first read without deleting originals.
- **Runtime data (`$XDG_DATA_HOME/nova/`, default `~/.local/share/nova/`):** `ipc.token`, `gemini_usage.json`, chat threads, `monitor_history.json` tiered telemetry rings, wake-word verifier/samples, and logs.

## Data & IPC Flow

- **Quickshell <-> Daemon:** `DaemonClient.qml` connects to `http://127.0.0.1:47920` using `X-Nova-Token` (read from `~/.local/share/nova/ipc.token`). Events stream over compact NDJSON SSE.
- **Hyprland / Voice <-> Notch:** `qs -c nova ipc call island <cmd>` invokes `IslandIpc.qml` (`toggle`, `open`, `close`, `step`, `state`, `snapshot`, `osd`, `topbar`, `focus`, `prompt`).
- **Quickshell <-> `nova-sysmon`:** `TaskMonitor.qml` communicates over stdin/stdout NDJSON (`STATIC`, `QUICK`, `SAMPLE`, `SAMPLE_NOGPU`, `QUIT`).

## Performance & Memory Invariants

- **Idle `nova-sysmon`:** Sends lightweight `QUICK` every 3s when Monitor tab is closed (<0.5ms, ~0% CPU, ~328 kB PSS), keeping 60-point graphs warm on open; stops cleanly during fullscreen games.
- **Lazy Tab Loading:** `NovaIsland.qml` loads tab QML asynchronously and evicts idle tabs 60s after collapse (preserving live Agent/streaming Chat sessions). Dynamic fallback heights match empty `Agent`/`Chat` input-only state.
- **Audio Visualizer:** Native `nova-daemon` `StereoFftAnalyzer` runs at 30 FPS / 2048-pt `rustfft` capturing `@DEFAULT_MONITOR@` over `libpipewire`, broadcasts `viz_bars` over SSE, and auto-stops after ~2s with 0 subscribers (`nova-viz.py`/`parec` retired).
- **Self-Knowledge Cache:** `knowledge.rs` caches `docs/wiki/` + latest git commits for 60s in memory — zero background timers and zero file watchers.
- **Desktop & App Tools (`desktop-and-apps` wiki):** 100% on-demand — native Rust Wayland screencopy (`POST /api/capture/screenshot`) and virtual input protocols (with `grim`/`wtype`/`ydotool` CLI fallbacks), `hyprctl`, pure-Rust `mozLz40\0` Zen tab decoding, immutable read-only SQLite, `fd`/`rg`/`pdftotext`, `playerctl`, and guarded `computer_use` (`ApprovalWaiter::LocalConfirm` + `/api/computer-use/stop` kill switch) execute on Tokio's blocking pool only when called.

## Security & Quality Gates

- Loopback-only HTTP bind (`127.0.0.1:47920`), constant-time token comparison, and strict `Origin` checks.
- Strict `make lint` gates (**0/0/0/0**): zero hardcoded hex outside `Theme.qml`, zero hardcoded user home paths, zero `Process {}` inside `shell/modules/`, zero `new Function` calls.
- CI verifies `cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo test --workspace`, `nova-sysmon` hardening (`PIE`, `GNU_RELRO`, `BIND_NOW`, `NX`), NDJSON protocol test, and JS unit tests.
