# Workflows, Shortcuts & Commands

## Notch IPC (`qs -c nova ipc call island ...`)

- `toggle <mode>` / `open <mode>` / `close` — expand, switch, or collapse (`search`, `agents`, `chat`, `system`, `apps`, `focus`, `clip`).
- `step <delta>` — cycle main tabs (`1` next, `-1` previous).
- `state <page>` / `snapshot` — return JSON snapshot of live notch state (`current`, `all`, or specific page).
- `action '<json>'` — unified JSON command bus across all 7 tabs (`system`, `focus`, `calendar`, `monitor`, `clip`, `search`, `agent_chat`), returning `{ ok, domain, action, summary, state }`.
- `topbar` — toggle the optional flush top bar.
- `osd <kind>` / `focus` / `prompt <action>` — trigger OSDs, focus input, or handle urgent approval prompts.

## Unified Tool Engine (Live Voice & Chat)

- **Voice Modes:** `live` (NOVA Live, `gemini-live-1`, Thai/English female assistant), `quiz` (Spoken Mock Quiz), `translate` (Live Translation, `gemini-4-live-translate`, no tools), plus recording/dictation modes (`note-record`, `meeting`, `ptt`).
- **Chat Tool Calling:** All API Chat providers (Gemini Interactions, OpenAI/Groq/OpenRouter/Ollama with auto-fallback, and Anthropic) share the same local tool belt below via `crates/nova-daemon/src/chat/tools.rs` (excluding voice-only `start_recording` and `stop_session`).
- **Shared Tools:**
  - `nova_knowledge` — look up NOVA's own wiki pages, architecture, notch features, shortcuts, or recent git commits.
  - `control_notch` / `get_notch_state` — open/close/switch/read any notch page.
  - `notch_system` — brightness, volume/mute/mic/sink, Wi-Fi, Bluetooth, Night Light, Stay Awake, Power Saver, Charge Limit, Auto-Rotate, DND, clear notifications, display mode, topbar, keyboard layout.
  - `notch_focus` — start/pause/toggle/reset/set_mode/status Pomodoro timer.
  - `notch_calendar` — list/add/toggle_done/delete events & special BD/Anni dates.
  - `notch_monitor` — summary, focus chart (`cpu`/`memory`/`disk`/`network`/`gpu`/`overview`), range (`3m`–`24h`), filter, pause/resume, NVMe SMART, signal non-protected process.
  - `notch_utility` — clipboard (`list`/`copy`/`pin`/`delete`/`clear` w/ confirm), search (`calc`/`query`/`run`), Agent/Chat (`approve`/`deny`/`skip_question`/`new_chat`/`new_agent`/`switch_chat`).
  - `list_workspaces` / `switch_workspace` / `close_window` / `close_tab` — Hyprland window & workspace control.
  - `set_volume` / `media_control` / `open_app` / `open_url` — audio, playback, apps, and URLs/YouTube search.
  - `open_agy_terminal` / `send_agy_prompt` — launch interactive `agy` terminal or send headless prompt to Agent tab.
  - `remember_fact` / `forget_memory` — shared cross-mode memory.
  - `start_recording` / `stop_session` — switch to audio recording or hang up cleanly.

## Chat & Agent Slash Commands

- **Chat:** `/record`, `/stop`, `/cancel`, `/memory`, `/remember <fact>`, `/forget <word>`, `/new`, `/history`, `/delete`.
- **Search Prefixes:** `@` windows, `=` calculator, `>` shell command.

## HTTP Knowledge Endpoint

- `GET http://127.0.0.1:47920/api/knowledge` (requires `X-Nova-Token`):
  - `?topic=list` — list wiki pages + current branch + latest 5 commits.
  - `?topic=recent&limit=10` — recent git commits.
  - `?topic=<slug>` — full page (`overview`, `architecture`, `project-structure`, `notch-features`, `desktop-and-apps`, `workflows-and-shortcuts`, `changelog`, `roadmap`).
  - `?q=<keywords>` — search across all wiki sections and recent commits.

## Development & Verification Targets

- `make build-sysmon check-binary` — build hardened C `nova-sysmon` and verify `PIE/RELRO/BIND_NOW/NX`.
- `make test-sysmon` — 5-command NDJSON protocol test.
- `make impact` (`make impact BASE=main`) — inspect reverse dependents, linked runtime configs, and required verification gates for the current diff.
- `make lint` — Python/Bash syntax, no `.bak*` clutter, strict `0/0/0/0/0` health gates (including borderless `border.width`).
- `make test-js` — run pure-JS unit test suite (`qml6` or `node`).
- `CARGO_BUILD_JOBS=6 cargo test --workspace` — Rust unit & HTTP integration tests (job-capped for glitch-free audio).
- `make smoke` — verify `nova-sysmon` JSON, Quickshell symlink, and live IPC.
- `CARGO_BUILD_JOBS=6 make install-bins` — build & atomically install release `nova-daemon` and `nova-hook`.
