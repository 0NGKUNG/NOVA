# NOVA Production Roadmap & Release Standards

NOVA is evolving into a self-contained, production-grade desktop companion and AI environment where a fresh setup requires only **Arch Linux + Hyprland + NOVA**.

## Engineering & Release Standards

- **One focus per release:**
  - `0.Y.0` (minor): strictly **1 cohesive domain or feature** per release.
  - `0.Y.Z` (patch): **focused fixes, hardening, or cleanup only** — never bundled with new features.
- **Branch-per-release workflow:** Patches use `fix/v0.Y.Z-<topic>` and features use `feat/v0.Y-<topic>`; verify all gates before merging `--no-ff` to `main`, creating the annotated tag, deleting the merged branch, and pushing `main` + tag.
- **Strictly borderless UI:** Follow `AGENTS.md` — depth via tonal surface layering, typography contrast, and spacing; zero decorative borders or box-in-box nesting.
- **Release gates (required before every tag):**
  - `make build-sysmon check-binary test-sysmon test-js lint`
  - `cargo fmt --all -- --check`
  - `cargo clippy --workspace --all-targets -- -D warnings`
  - `cargo test --workspace`
  - `qmllint` on modified QML files
- **Rollback-friendly tags:** Annotated tags with subjects ≤ 60 characters (`NOVA vX.Y.Z — Concise Summary`), crisp area bullets, and `Base: <prev> (<sha>) -> <sha>`.

---

## Stage A — Stabilize & Clean Current Base (`v0.11.x`)

### `v0.11.3` — Critical Safety, Live Voice & Sysmon Fixes
- Atomic `0600` secret/config writes in `nova-core/src/fs_utils.rs` (no world-readable window, no unlink-before-rename).
- `SIGTERM`/`SIGINT` graceful shutdown in `nova-daemon` with voice/child cleanup.
- NOVA Live fixes: honor `voice.json` barge-in thresholds, prioritize `nova_voice_clean` for echo-cancelled Live mic, guard failed startup flush from entering main loop, cancel reconnect immediately on stop, and restore `mic_auto_unmuted` on forced abort.
- Linux terminal launcher in `system_tools/launch.rs` (`kitty` + env-passed prompt, `#[cfg(windows)]` guard).
- Browser binary allowlist fix (`brave`, `google-chrome-stable`, `vivaldi`) in `live_tools/system.rs`.
- `HyprlandService.qml` classic `preserveCursor` `$1` overwrite fix; `IslandIpc.qml` `audio_sink` property names and `signal_process` confirmation + `-KILL` mapping.
- Orphan protection (`PR_SET_PDEATHSIG`) in `nova-wakeword.py` and `nova-viz.py`; stdin secret/token handling in `scripts/nova-voice`.
- `nova-sysmon` strict-weak-ordering `qsort()` fix (integer quantization), `buf_printf` format checking attribute, and AMD `k10temp`/`zenpower` temperature probing.

### `v0.11.4` — Async Hygiene, Reliability & Packaging
- Move blocking `pactl`/`ffmpeg`/`ffprobe`/`wpctl`/capability probes off Tokio async workers (`spawn_blocking` + cached PipeWire targets).
- Replace global `.lock().unwrap()` calls with an unpoisoned lock helper across `nova-daemon`.
- Guard `ClipboardService` concurrent process reuse, split `TaskMonitor.detailsProc`, add `sysmonProc` crash restart with backoff, fix `CaptureService.openPicker()` race & `stopRecording()` timeout, fix `SettingsDiagService.restartQuickshell()` `&&` bug, and fix `PowerDisplayService` `transform` range (`0..7`).
- Extract shared `HyprlandFocusController.qml` and apply 2-step focus release to `CaptureOverlayWindow` and `CaptureAnnotateWindow`.
- Fix `packaging/PKGBUILD` (`openssl`, `binutils`, `pkgconf`, checksums, `docs/wiki/`, `scripts/nova-voice`, synced systemd unit), `Makefile` file target for `nova-sysmon`, CI (`qmllint`, `qml6`, C lint), and drifted wiki/README docs.

### `v0.11.5` — De-bloat, Deduplication & Borderless Gate
- Remove unused components in `shell/components/`, orphaned `shell/utils/TaskChartUtils.js`, 4 dead Live tool handlers, broken `#[cfg(windows)]` blocks, and stale desktop-shell CORS origins.
- Remove decorative `border.width` violations across the 7 audited QML files to pass `AGENTS.md` cleanly.
- Unify duplicated formatters (`Formatters.js`), icon caches (`StateUtils.iconPathForClass`), clipboard copy (`ClipboardService.copyText`), the 7× Gemini pool retry loop + shared `reqwest::Client`, and `nova-hook` shared envelope structs.

---

## Stage B — Maintainability Refactor (`v0.12.0`)

### `v0.12.0` — NOVA Live & Shell Modularity Refactor
- Introduce `VoiceTool` trait + `VoiceToolRegistry` with an automated schema-vs-dispatch parity test so adding, tuning, or retiring tools happens in one place.
- Move audio DSP (`BandSmoother`, `SilenceGate`, `BargeInDetector`), `LiveTransport` trait (header auth, swappable transport), and `AudioBridge` into `crates/nova-voice/`.
- Add async NOVA Live session tests (mock WebSocket server, startup flush error, `GoAway` reconnect, barge-in, abort cleanup).
- Split oversized QML modules cleanly: `IslandIpc.qml`, `AppsTab.qml`, `CaptureNotchBar.qml`, `MonitorFocusView.qml`, `CaptureAnnotateWindow.qml`, `NovaSettingsWindow.qml`.

---

## Stage C — Self-Contained Native Stack (`v0.13.0` → `v1.0.0`)

| Version | Single Focus | Key Deliverable |
|---|---|---|
| **`v0.13.0`** | **Native Hyprland Socket & D-Bus System Stack** | Direct `.socket.sock`/`.socket2.sock` client + Rust `zbus` services (Wi-Fi, Bluetooth, MPRIS2, Power, Backlight, Idle Inhibit, Notifications); retire `hyprctl`, `nmcli`, `bluetoothctl`, `busctl`, `brightnessctl`, `powerprofilesctl`, `systemd-inhibit`, `notify-send`, legacy fallbacks, and Wi-Fi/BT Python helpers. |
| **`v0.14.0`** | **Native Wayland Clipboard & Night Light** | `zwlr_data_control_manager_v1` clipboard history/pin store + `zwlr_gamma_control_manager_v1` color temperature ramp; retire `cliphist`, `wl-clipboard`, and `hyprsunset`. |
| **`v0.15.0`** | **Native Rust Dev & Imaging Tools** | Pure-Rust `image`, `ignore`+`regex`, `rusqlite`, `pdf-extract`, and Hyprland bind parser; retire `magick`, `fd`, `rg`, `sqlite3`, `pdftotext`, `luac`, `nova-hypr-binds.py`, and `crop-art-border.py`. |
| **`v0.16.0`** | **Native Wallpaper Engine & Dynamic Palette** | Quickshell `WlrLayer.Background` wallpaper renderer + lazy Picker + pure-Rust k-means accent extraction (`Auto from Wallpaper` alongside Catppuccin presets); retire external wallpaper daemons. |
| **`v0.17.0`** | **Native Lock Screen** | Lazy `WlSessionLock` overlay in Quickshell with borderless glass clock, media controls, and PAM authentication; retire `hyprlock`. |
| **`v0.18.0`** | **3-Tier Lock Safety, Fault Isolation & 11-Stage Stress Suite** | Supervised standalone `nova-lock` with warm standby & mirror-reverse cross-fade, `FaultGuard` + JSONL error logs, cold-expand GPU prewarm, and full 11-stage `make stress`. |
| **`v0.19.0`** | **Native PipeWire Audio, FFT & ONNX Wake Word** | Native C99/Rust `libpipewire` PCM streaming/routing + real-time 24-band stereo `rustfft` visualizer + in-process `ort` running `hey_nova.onnx`; retired `pw-record`/`pw-play`/`wpctl`/`pactl`/`parec`, `nova-viz.py`, `nova-wakeword.py`, and the Python wake-word venv. |
| **`v0.20.0`** | **Native VA-API Recorder & `nova` CLI** | Direct screencopy → `h264_vaapi`/`hevc_vaapi` + PipeWire AAC MP4 recorder (with `libx264` SW fallback) + unified `nova` CLI (`doctor`, `status`, `capture`, `record`, `lock`, `overview`, `wallpaper`, `theme`, `wakeword`, `logs`, `reload`, `test`); retired `gpu-screen-recorder`/`wf-recorder` subprocesses. |
| **`v0.21.0`** | **Notch Drop Shelf & Presentation Mode** | Cross-workspace `Drag.Automatic` file staging shelf + 1-click Projector/DND/Mirror-Extend mode + Capture OCR/Pin-to-Screen. |
| **`v1.0.0`** | **Production "Arch + Hyprland + NOVA"** | Minimal `PKGBUILD` (`quickshell`, `hyprland`, `pipewire`), multi-monitor & HiDPI hardening, cold-start & idle RAM/GPU benchmark suite, and complete user documentation. |

### Post-Native Polish Backlog (Deferred Until Stage C Complete)
- **Search App Frecency:** Persist frequency + recency scores across restarts so most-used apps appear first on empty query and rank higher while typing.
