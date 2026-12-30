# NOVA Project Structure & Dependency Map

Authoritative map of every module, cross-boundary contract, and runtime config link in NOVA. Consult this page **before editing**, run `python3 scripts/nova-impact.py --files <paths>` to check reverse dependents, and run `make impact` before committing.

## High-Level Architecture & Dataflow

```text
+-----------------------+      +-----------------------+      +---------------------------+
|   Quickshell UI       |      |  QML Services         |      |  nova-daemon (Rust/Axum)  |
|   shell/modules/*     | ---> |  shell/services/*     | <--> |  127.0.0.1:47920          |
|   (borderless QML)    |      |  (27 singletons)      | HTTP |  /api/* + /api/events     |
+-----------------------+      +-----------------------+ /WS  +-------------+-------------+
          |                               |                                 |
          v                               v                                 +--> nova-core (models, XDG, risk, wiki, monitor)
  shell/components/*              stdio NDJSON / CLI                        +--> nova-platform (capabilities, compositor, Wayland)
  shell/config/*                  (nova-sysmon, hyprctl,                    +--> nova-voice (audio_io, modes)
  shell/utils/*.js                 pipewire, wakeword)                      +--> External APIs (Gemini Live / Chat / Vision)

Coding Agents (CLI) ---> nova-hook (fail-open relay) ---> POST /api/hook (nova-daemon)
```

---

## Complete Module Inventory

### Rust Workspace (`Cargo.toml`)

- **`crates/nova-core/`** — Shared domain library (used by `nova-daemon` and `nova-hook`):
  - `fs_utils.rs` — XDG paths, POSIX-atomic writes, `0600` secret file writes, legacy migration.
  - `knowledge.rs` — In-memory 60 s cached loader/search for `docs/wiki/*.md` (falls back to `/usr/share/nova`).
  - `monitor_store.rs` — Tiered `3m / 15m / 1h / 24h` telemetry ring buffers persisted to `monitor_history.json`.
  - `risk.rs` — Command/edit risk analyzer and unified diff preview generator.
  - `models/{mod,agents,chat,hook,session,settings}.rs` — Shared serde models (incl. `NormalizedHookEnvelope`, `HookRelayResponse`, `ProcessAncestor` shared with `nova-hook`).
- **`crates/nova-platform/`** — Host, compositor socket, native D-Bus & Wayland abstraction:
  - `capabilities.rs` — `HostCapabilities` probe (backlight, charge limit, internal monitor via socket, `hyprConfigMode`, recorder, VA-API, `nativeHyprSocket`, `nativeDbus`, `waylandDataControl`, `waylandGammaControl`).
  - `compositor.rs` — `HyprlandAdapter` supporting both `hyprland.lua` and `hyprland.conf`.
  - `hyprland_socket.rs` — Direct `.socket.sock` requests (`j/*`, `dispatch`, `[[BATCH]]`, `eval`, `keyword`, `switchxkblayout`, `reload`, cursor-preserving move/close) and `.socket2.sock` live event listener.
  - `dbus/{mod,backlight,bluetooth,inhibit,mpris,network,notifications,power,udisks}.rs` — Native `zbus` system/session services (backlight, BlueZ Agent1, logind idle inhibit, MPRIS2, NetworkManager Wi-Fi, Notifications, PowerProfiles + Power Saver preset, UDisks2 NVMe SMART).
  - `env.rs` — Binary path resolution (`PATH`, `~/.local/bin`).
  - `hypr_binds.rs` — Native Hyprland Lua/conf keybind parser, mutator, and pure-Rust Lua syntax validator (retires `nova-hypr-binds.py` and `luac`).
  - `imaging.rs` — Pure-Rust album-art border cropper and JPEG grid/Set-of-Marks/crosshair overlay renderer (retires `crop-art-border.py` and `magick`).
  - `wallpaper.rs` — Wallpaper directory scanner, validator, and pure-Rust 6-cluster k-means accent palette extractor.
  - `wayland/{mod,capture,clipboard,gamma,input}.rs` — Socket discovery (`discover_wayland_socket`), pure-Rust screencopy capture, `zwlr_data_control_manager_v1` clipboard manager & store, `zwlr_gamma_control_manager_v1` night light ramps, and virtual pointer/keyboard helpers.
- **`crates/nova-voice/`** — Shared voice, DSP, transport & PipeWire I/O primitives:
  - `audio_io.rs` — `detect_audio_tools`, `wpctl` mute helpers, `resolve_live_mic_target` (`nova_voice_clean` > `rnnoise_source`), `resolve_echo_cancel_sink`, `spawn_live_pcm_recorder_with_target`, `spawn_live_pcm_player_with_sink`, WAV duration/MP3 compression/chunking, `write_markdown_note`.
  - `dsp.rs` — Pure PCM/Goertzel helpers, `BandSmoother`, `SilenceGate` (`SilenceGateAction`), `BargeInDetector` (exact `voice.json` thresholds, zero hidden clamping).
  - `transport.rs` — `DEFAULT_LIVE_WS_URL`, `LiveFrame`, `WsLiveConnection::connect_with_header_auth` (`x-goog-api-key`), `AudioBridge` (PipeWire + `from_streams` test seam).
  - `modes.rs` — Built-in & custom voice mode presets (`note-record`, `meeting`, `ptt`, `live`, `quiz`, `translate`).
- **`crates/nova-hook/`** — Standalone fail-open CLI hook relay:
  - `src/main.rs` — Fast relay forwarding agent hook events to `nova-daemon` (`127.0.0.1:47920`).
- **`crates/nova-cli/`** — Unified `nova` CLI (`~/.local/bin/nova` / `/usr/bin/nova`):
  - `src/{main,client,doctor,commands}.rs` — `doctor`, `status`, `capture`, `record`, `lock`, `overview`, `wallpaper`, `theme`, `wakeword`, `logs`, `reload`, `test`.
  - `main.rs` — Reuses `nova_core::models` hook structs; enforces 100 ms connect timeout and exits cleanly when daemon is offline.
- **`crates/nova-daemon/`** — Headless Tokio + Axum backend (`127.0.0.1:47920`):
  - `lib.rs` — Runtime entry, `lock_unpoisoned<T>(&Mutex<T>)`, graceful shutdown hook invoking `chat::voice::shutdown_cleanup`.
  - `bin/nova_daemon.rs` — Binary entrypoint.
  - `agents.rs`, `agents/{acp/{mod,parser},agy/{mod,auth,models},profiles}.rs` — Coding agent adapters (ACP + `agy` CLI).
  - `agy_admin/{mod,customizations,login,ops,plugins_mcp,settings}.rs` — Agent admin, skills, MCP, plugins, OAuth login.
  - `agy_hooks.rs` — Hook installation/sync and backup pruning.
  - `chat/{mod,memory,pool,providers,sse,storage,tools}.rs` — Multi-provider chat streaming, shared cross-mode memory, Gemini key pool + `shared_gemini_http_client()` + `with_gemini_pool_retry()`, `VoiceRuntimeConfig`, chat tool definitions.
  - `chat/voice/{mod,commands,gemini_audio,live,tests}.rs` — Recording/STT/TTS pipeline, Jarvis command dispatch, Gemini Live WebSocket session loop built on `nova_voice::{dsp, transport}` with `spawn_live_session_with_runtime` and async mock-WS tests (startup flush, barge-in, `GoAway` resumption, clean stop).
  - `chat/voice/live_tools/{mod,registry,apps,computer_use,files,hypr,notch,notch_actions,schema,screen,system,vision_grounder}.rs` — Unified `VoiceTool` trait + `VoiceToolRegistry` (`registry.rs`, single registration + schema-vs-dispatch parity tests), declarations (`schema.rs` + `LiveToolOutcome::ok/err`), dispatch (`mod.rs`), desktop/app/screen/vision executors (`vision_grounder.rs` uses shared `reqwest::Client` and runtime-safe `run_async`).
  - `server/{mod,agy,calendar,capture,chat,http,knowledge,monitor,sessions,system,voice,workspace,tests}.rs` — HTTP/WS router, auth middleware, CORS loopback guard, `_shutdown` instant graceful teardown, native `/api/system/*` socket/D-Bus routes (incl. 30 s TTL cache on `/api/system/capabilities`), compact NDJSON `/api/events` stream.
  - `state/{mod,background,cli_stream,formatting,git_utils,past_sessions,rewind,session_merge,session_ops,transcripts,warm_pool,worktree}.rs` + subdirs `acp_dispatch/`, `dispatch/`, `hook_handler/`.
  - `system_tools/{mod,attachments,launch,workspace_exec}.rs` — Linux URL/editor/kitty launchers, attachments, workspace execution.

### Native C Telemetry (`native/nova-sysmon/`)

- `sysmon.h`, `main.c`, `buf.c`, `sys.c`, `proc.c` — Hardened (`PIE`, Full `RELRO`, `BIND_NOW`, `NX`, stack protector, `_FORTIFY_SOURCE=3`) NDJSON helper compiled to `shell/scripts/nova-sysmon`.

### Quickshell UI (`shell/`)

- **Entry & Config (`shell/`, `shell/config/`):**
  - `shell.qml` — Root bootstrap, single-instance guard, fail-closed `LazyLoader` hosts (`NovaIslandWindow`, `NovaSettingsWindow`, `CaptureOverlayWindow`, `CaptureAnnotateWindow`, `WorkspaceOverviewWindow`).
  - `lock_entry.qml` — Isolated standalone Wayland session-lock entrypoint (supervised by `shell/scripts/nova-lock`).
  - `lock_fallback.qml` — Zero-local-import ultra-minimal NOVA Safe-Mode fallback lock screen engaged instantly if `lock_entry.qml` crashes.
  - `Config.qml` + `ConfigLoader.js` — Portable hardware/theme overrides loaded from `~/.config/nova/shell.json` (sample: `shell.example.json`).
  - `Theme.qml` — **Only** file allowed to contain `#hex` colors; defines Catppuccin Mocha palette, tonal glass layers, spacing, and typography.
  - `Icons.qml` — Centralized Nerd Font / icon helpers.
- **Shared Components (`shell/components/`):**
  - `ActionPillButton.qml`, `BadgePill.qml`, `DrawerShell.qml`, `FilterChip.qml`, `HoverActionIcon.qml`, `HyprlandFocusController.qml`, `IslandComposerFrame.qml`, `IslandSearchField.qml`, `SearchableDrawer.qml`, `StickyScrollController.qml` (registered in `qmldir`).
- **Services (`shell/services/` — 27 singletons + coordinators/IPC helpers):**
  - Core/daemon: `DaemonClient`, `MissionControlService`, `StateUtils` (`iconPathForClass` cache), `ShellCoordinator`, `IslandIpc` (coordinator + `IpcSnapshotBuilder`, `IpcSystemHandler`, `IpcCalendarHandler`, `IpcMonitorHandler`, `IpcUtilityHandler`), `IslandState`, `PromptController`, `SettingsDiagService`, `FaultGuard` (JSONL fault logger & module health), `LockService` (delegates to isolated `shell/scripts/nova-lock` when not standalone; `Quickshell.Services.Pam` auth).
  - Desktop/hardware: `HyprlandService`, `DesktopService`, `AudioService`, `NetworkService`, `BluetoothService`, `PowerDisplayService`, `NotifService`, `ClipboardService` (`copyText` + pin/delete queues), `TaskMonitor` (`sysmonProc` backoff + split `procDetailsProc`/`nvmeSmartProc`).
  - Features: `SearchService`, `AgentService`, `AgyAuthUsageService`, `ChatService`, `VoiceService`, `FocusService`, `CalendarService`, `HolidayService`, `CaptureService`, `LyricsService`, `MediaArtService`, `MediaViz`.
- **UI Modules (`shell/modules/`):**
  - `bar/` — `TopBar`, `Workspaces`, `StatusRight`.
  - `capture/` — `CaptureOverlayWindow`, `CaptureAnnotateWindow` (+ `AnnotateDraw.js`, `AnnotateStage`, `AnnotateBottomDock`).
  - `overview/` — `WorkspaceOverviewWindow` (borderless 3×3 floating grid).
  - `wallpaper/` — `WallpaperLayer` (`WlrLayer.Background` crossfade & Solid Black renderer).
  - `lock/` — `LockScreenHost` (`WlSessionLock`), `LockScreenSurface` (borderless frosted clock, EN/TH layout, PAM auth, media controls, power actions).
  - `settings/` — `NovaSettingsWindow` (+ `SettingsSidebar`), `SettingsRegistry.js`, shared controls (`Settings{Button,Group,NavRow,PageShell,Row,ScrollBar,Segmented,Slider,Toggle}`), pages (`AgentsSessionsPage`, `ApiProvidersPage`, `DiagnosticsPage`, `MemoryPrivacyPage`, `ShortcutsPage`, `SystemHardwarePage`, `VoiceVisionPage`), plus `agents/{Account,Extensions,Models,Sessions}SubPage` and `system/{Bluetooth,Display,Network,Power,Sound}SubPage`.
  - `island/` — `NovaIslandWindow`, `NovaIsland`, `LiveVoiceBars`, `MediaPalette`, `NotchBars`, 7 tabs (`SearchTab`, `AgentsTab`, `ChatTab`, `SystemTab`, `AppsTab`, `FocusTab`, `ClipboardTab`), plus domain subdirs:
    - `agents/` (32 files: drawers, cards, diff viewer, `AgentKeyRouter.js`, `AgentMarkdownHtml.js`, `AgentSlashCatalog.js`, `AgentThemeUtils.js`).
    - `chat/` (`ChatComposerDock`, `ChatFeedView`, `ChatHistoryDrawer`, `ChatMessageDelegate`, `ChatStreamingCard`, `ChatTopBar`).
    - `notch/` (`ApprovalCard`, `CaptureNotchBar`, `CapturePickerBar`, `CapturePreviewCard`, `CollapsedPillBar`, `ConcaveEar`, `IslandHeaderTabs`, `QuestionCard`, `ToastPill`, `WallpaperNotchStrip`).
    - `system/` (22 files: Bento calendar, quick controls, Wi-Fi/BT/Sound/Display overlays, notifications inbox, media player & synced lyrics).
    - `tasks/` (14 files: `MonitorFocusView`, `MonitorHardwareBreakdown`, `MonitorMomentSidebar`, `MonitorHistory.js`, `TaskChartUtils.js`, `TaskModelBuilder.js`, `TaskProcessActions`, `TaskCommandRouter`, process list/rows/inspector/menu, spark strip, system info pane).
- **Pure-JS Utilities (`shell/utils/`):**
  - `CalendarLogic.js`, `Formatters.js` (single source of truth for CPU/RAM/rate/time/HTML/heatmap helpers), `MathEval.js`, `OverviewLogic.js`, `ThaiHolidays.js`.
- **Scripts & Assets (`shell/scripts/`, `shell/assets/wakeword/`):**
  - `nova-lock` (isolated lock supervisor + instant Safe-Mode fallback + JSONL error logger), `nova-sysmon` (compiled binary), `_nova_common.py`, `fetch-lyrics.py`, `nova-a11y-marks.py`, `nova-sysmon-extra.py`, `sync-th-holidays.py`.
  - Bundled model: `hey_nova.onnx`, `hey_nova.onnx.data`.

### Tests, Tooling, Packaging & Docs

- `tests/js/` — `suite.js` (289 assertions), `run_qml.qml` (Qt 6 V4), `run_node.js` (CI Node.js runner with `.import` loader).
- `tests/qml/` — Headless Qt 6 QML tests (`test_island_expand`, `test_wallpaper_strip`, `test_clip_sizing`, `test_lock_service`, `test_lock_dots`, `test_fault_guard`).
- `tests/nested/` — Isolated headless/nested Hyprland Lua config (`nested-hypr.lua`) & real lock/crash-fallback stress harness (`stress_lock.sh`).
- `tests/log_audit.py` — Strict log anomaly, unexpected warning/error, JSONL fault, and coredump auditor.
- `tests/stress_features.py` — Deep 13-feature functional stress suite (Search/Calc, Focus, Calendar CRUD, Monitor, Clipboard, System panels, Agents/Chat, all 7 Settings + 10 sub-pages, Wallpaper, Overview, Capture, Daemon API + auth/fuzz, helper scripts).
- `tests/stress_perf.py` — Cold vs warm 7-tab expand latency, `FrameAnimation` jank, overlay/daemon latency, and 50-cycle RSS/FD/zombie/idle-CPU soak suite (`make test-perf`).
- `tests/stress_security.py` — File-permission (`0600`), path traversal, IPC command injection, and secret/token log-leak audit (`make test-security`).
- `tests/stress_resilience.py` — Config corruption recovery, clean-install idempotency, TH/EN & 200-window high-volume layout, concurrency race storm, daemon restart auto-reconnect, and keyboard/focus check (`make test-resilience`).
- `tests/stress_all.sh` — Full 11-stage stress, performance, security, resilience & safety verification suite (`make stress`).
- `scripts/` — `nova-voice`, `nova-voice-demo`, `nova-impact.py` (automated change-impact checker).
- `systemd/nova-daemon.service` — Portable user unit (`PartOf=graphical-session.target`, `TimeoutStopSec=5`).
- `packaging/PKGBUILD` — Arch Linux recipe synced directly from `systemd/nova-daemon.service`.
- `install.sh` — Idempotent installer (`--prefix`, `--skip-build`, `--skip-service`, `--init-config`, `--dry-run`).
- `.github/workflows/ci.yml` — Runs `cargo fmt/clippy/test`, `make build-sysmon check-binary lint test-sysmon test-js`, and `./install.sh --dry-run`.
- `docs/wiki/` — `overview`, `architecture`, `project-structure`, `notch-features`, `desktop-and-apps`, `workflows-and-shortcuts`, `roadmap`, `changelog`.

---

## Cross-Boundary Contract & Change-Impact Matrix ("If You Change X → Check Y")

### A. Daemon HTTP / NDJSON / WS API ↔ QML Services

| Daemon Route / Event | QML / Client Consumer | Regression Check |
|---|---|---|
| `/api/events` (NDJSON SSE), `/ws`, `_shutdown` | `DaemonClient.qml` | `server::tests::ndjson_events_stream_*`, `<1 s` `systemctl --user restart nova-daemon.service` |
| `/api/snapshot`, `_snapshot_dirty` | `DaemonClient.qml`, `MissionControlService.qml`, `AgentService.qml` | Compact diff stripping & live approval updates |
| `/api/system/capabilities` (30 s TTL cache) | `PowerDisplayService.qml`, `CaptureService.qml` | `caps #2` warm latency `<1 ms`; `nativeHyprSocket` / `nativeDbus` flags; `hyprConfigMode` updates `refreshMonitorsFileStatus()` |
| `/api/system/hypr/*`, `hypr_event` | `HyprlandService.qml`, `DesktopService.qml`, `PowerDisplayService.qml`, `CaptureService.qml`, `SearchService.qml` | Direct `.socket.sock` queries/dispatches & `.socket2.sock` live push |
| `/api/system/{brightness,power-saver,inhibit,notify,wifi/*,bluetooth/action,nvme-smart,night-light,clipboard*,shortcuts*,media/crop-art,wallpaper*}`, `clipboard_changed`, `wallpaper_changed` | `PowerDisplayService.qml`, `NetworkService.qml`, `BluetoothService.qml`, `ClipboardService.qml`, `CaptureService.qml`, `SettingsDiagService.qml`, `MediaArtService.qml`, `WallpaperService.qml`, `ShellCoordinator.qml`, `FocusService.qml`, `TaskMonitor.qml` | Zero external CLI wrappers; live D-Bus, Wayland, imaging, binds & wallpaper palette |
| `/api/capture/screenshot`, `/api/capture/file-attachment` | `CaptureService.qml`, `ChatService.qml` | Region/window/screen capture, preview dismiss (`3500 ms`), Ask NOVA attachment |
| `/api/monitor/ingest`, `/api/monitor/history` | `TaskMonitor.qml`, `MonitorFocusView.qml` | `3m / 15m / 1h / 24h` chart hydration & spike pins |
| `/api/chat/*`, `/api/chat/voice/*`, `voice_state`, `voice_live`, `voice_job` | `ChatService.qml`, `VoiceService.qml`, `LiveVoiceBars.qml` | Recording, TTS, Live talk/translate, mid-talk steering |
| `/api/settings/gemini-pool`, `/api/settings/voice-config` | `ApiProvidersPage.qml`, `VoiceVisionPage.qml`, `VoiceService.qml` | Secret mode `0600`, clamping bounds in `pool.rs` |
| `/api/knowledge` | `nova_knowledge` Live/Chat tool | `?topic=list`, `?topic=project-structure`, `/usr/share/nova` fallback |
| `/api/hook` | `crates/nova-hook/src/main.rs` | `nova-core/src/models/hook.rs` shared serde camelCase schema |

### B. Runtime User Configs & Live Services ↔ Code Consumers

| Live Config / Unit | Code Consumers | Watch Out For |
|---|---|---|
| `~/.config/nova/voice.json` | `pool.rs` (`VoiceRuntimeConfig`), `live.rs`, `nova-voice::wakeword` | Clamping & effective values (`bargeInRms: 0.042`, `bargeInFrames: 4`); changing override logic can silently break steering |
| `~/.config/pipewire/pipewire.conf.d/60-nova-voice-clean.conf` | `nova-voice/src/audio_io.rs` (`resolve_live_mic_target`), `live.rs` | `webrtc.gain_control = false` prevents speaker echo loop; `echo_cancel=true` required for barge-in |
| `~/.config/nova/shell.json` | `Config.qml`, `ConfigLoader.js`, `shell.example.json` | Loopback guard on `daemonBaseUrl`, valid `accentPreset`, live FileView reload |
| `~/.config/nova/gemini_pool.json` & `chat_secrets.json` | `nova-core/fs_utils.rs`, `chat/pool.rs`, `chat/storage.rs` | Must remain `0600` POSIX-atomic writes; never log raw keys |
| `~/.config/systemd/user/nova-daemon.service` | `systemd/nova-daemon.service`, `packaging/PKGBUILD`, `install.sh` | Keep `TimeoutStopSec=5`, `PartOf=graphical-session.target`, and run `daemon-reload` after edits |
| `~/.local/share/nova/{ipc.token,monitor_history.json,clipboard/index.json,memory.md,gemini_usage.json}` | `DaemonClient.qml`, `monitor_store.rs`, `wayland/clipboard.rs`, `memory.rs`, `pool.rs` | Always use `Config.dataDir` / `nova_data_dir()` — never hardcode paths; `clipboard/` migrates legacy `clip-pins.json` once |

### C. NOVA Live Voice & Unified Tool Belt Chain

Changing any voice or tool behavior requires checking all linked layers:
1. `crates/nova-voice/src/audio_io.rs` (PipeWire targets, `pw-record`/`pw-play` flags)
2. `crates/nova-daemon/src/chat/voice/live.rs` (startup resolution, silence gate, barge-in, reconnect, teardown)
3. `crates/nova-daemon/src/chat/voice/mod.rs` (recording/TTS lifecycle, `spawn_blocking`, `shutdown_cleanup`)
4. `crates/nova-daemon/src/chat/pool.rs` (`VoiceRuntimeConfig`, `shared_gemini_http_client`, `with_gemini_pool_retry`)
5. `crates/nova-daemon/src/chat/voice/live_tools/schema.rs` ↔ `live_tools/mod.rs` ↔ executor modules (`apps`, `computer_use`, `files`, `hypr`, `notch`, `notch_actions`, `screen`, `system`, `vision_grounder`) ↔ `chat/tools.rs` ↔ `chat/voice/tests.rs`

### D. Hardware Telemetry Pipeline

`native/nova-sysmon/{sysmon.h,main.c,buf.c,sys.c,proc.c}` → `make build-sysmon check-binary test-sysmon` → `shell/scripts/nova-sysmon` → `shell/services/TaskMonitor.qml` → `TaskModelBuilder.js` / `MonitorHistory.js` → `AppsTab.qml` / `MonitorFocusView.qml` → `server/monitor.rs` → `nova-core/monitor_store.rs`.

### E. Hyprland Focus & Layer-Shell Stack

- `shell/components/HyprlandFocusController.qml` is shared by `WorkspaceOverviewWindow.qml`, `CaptureOverlayWindow.qml`, and `CaptureAnnotateWindow.qml` (uses `OnDemand` + `HyprlandFocusGrab` + 35 ms 2-step release to avoid Hyprland 0.57 `refocusLastWindow()` snap-back).
- `NovaIslandWindow.qml` handles its own `questionInputActive` exclusive mode + input mask.
- `HyprlandService.qml` + `crates/nova-platform/src/compositor.rs` must stay compatible with both `hyprland.lua` and `hyprland.conf`.

### F. Single-Source-of-Truth Shared Helpers

| Helper | Canonical Location | Dependents |
|---|---|---|
| Formatters & heat levels | `shell/utils/Formatters.js` | `TaskModelBuilder.js`, `AgentThemeUtils.js`, `AgentMarkdownHtml.js`, `ChatHistoryDrawer.qml`, `tests/js/suite.js` |
| App icon cache | `shell/services/StateUtils.qml` (`iconPathForClass`) | `WorkspaceOverviewWindow.qml`, `AppsTab.qml` |
| Clipboard write | `shell/services/ClipboardService.qml` (`copyText`) | `SettingsDiagService.qml`, `AgentsTab.qml`, `AgentUtilityCard.qml`, `AgentMarkdownView.qml` |
| Gemini HTTP client & retry | `crates/nova-daemon/src/chat/pool.rs` | `voice/mod.rs`, `providers.rs`, `memory.rs` |
| Wayland socket discovery | `crates/nova-platform/src/wayland/mod.rs` | `live_tools/mod.rs` |
| Hook serde structs | `crates/nova-core/src/models/hook.rs` | `crates/nova-hook/src/main.rs`, `nova-daemon/src/server/mod.rs`, `state/hook_handler/*` |

### G. Version & Packaging Sync Points

Every release bumps the exact same version in all 5 places:
1. `Cargo.toml` (`workspace.package.version` → updates `Cargo.lock`)
2. `packaging/PKGBUILD` (`pkgver`)
3. `README.md` (title & layout comment)
4. `shell/modules/settings/NovaSettingsWindow.qml` (`"NOVA vX.Y.Z"`)
5. `docs/wiki/changelog.md` (header & new section)
