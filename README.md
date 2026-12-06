# NOVA — Personal AI Agent Mission Control & Dynamic Island for Windows

**NOVA** is an Obsidian Instrument Windows desktop companion, Dynamic Island, Smart Approval Engine, Multi-Agent CLI Mission Control, Quick Chat, Calendar, and Focus HUD built on **Tauri v2 (Rust) + React 19 + TypeScript**.

See [INTERVIEW.md](./INTERVIEW.md) for the original 25-decision personalization blueprint.

## Highlights
- **Obsidian Instrument Dynamic Island & Hub Settings** (`#08080b` / `#0b0b0f` / `#0e0e14`):
  - Critically damped zero-bounce hover springs, magnetic cursor wake, fullscreen app/game suppression, and synthesized WebAudio stereo cues.
  - Switchable **NOVA** animated core orb + compact idle pill indicator with live agent activity pulses and notification badges.
  - Strictly contained Tauri v2 security (`withGlobalTauri: false`, strict CSP, localhost-only `:47920` IPC with constant-time token & Origin protection).
- **Multi-Agent CLI Mission Control (Antigravity, Codex CLI & Claude Code)**:
  - **Antigravity (`agy`)**: Native `agy acp --stdio` & persistent warm `stream-json` sessions, Orchestrator Planner/Executor role picker, `/btw` side questions, session fork, cloud remote agents, and full Workspace Admin (skills, custom agents, rules, MCP, plugins, desktop app policies, trusted workspaces, & storage).
  - **OpenAI Codex CLI (`codex`)**: Isolated multi-account `CODEX_HOME` profile switcher with live rate-limit usage windows, service tiers, reversible `notify` hook integration, session token telemetry, and Workspace Admin.
  - **Anthropic Claude Code (`claude`)**: Isolated multi-account `CLAUDE_CONFIG_DIR` profile switcher, reversible hooks, live inline `Edit`/`Write` diffs, and real-time context window + USD session cost telemetry (`ContextMeterPopover`).
- **Smart Approvals, Cross-CLI Rewind & Live Queue**:
  - **1st-Class Hook Relay (`target/release/nova-hook.exe`)**: <100ms fail-open native Rust CLI relay supporting Antigravity, Codex `notify`, and Claude Code hooks with dated config backups.
  - **Smart Approval Engine**: Command Risk Analyzer, 1-click Scoped Rule Builder, inline unified file-write diff previews, interactive `ask_question` cards, and IDE `file:line` jump.
  - **Turn Rewind & Live Queue**: Git shadow checkpoints (with diff-replay fallback) for safe turn-level rewind across AGY, Codex, and Claude Code, plus live follow-up message queueing and in-Island past CLI history.
- **Built-in Daily Companion Modules**:
  - **Multi-Provider Quick Chat**: Gemini, Anthropic, OpenAI, Groq, OpenRouter, Ollama/LM Studio, plus zero-key CLI relay (`AGY` / `Codex` / `Claude`), personas, and multi-format file/image attachments.
  - **Persistent Calendar**: Month & Repeat views, tag dots, snoozable lead-time notifications, and Hub preferences.
  - **Novadoro Focus Timer & Unified Notifications Inbox**: Right-docked Focus timer with Pomodoro cycle tracking and prioritized urgent/completion notifications.

## Quick Commands

```powershell
# Typecheck and run automated test suites
npx tsc --noEmit
npm test
cargo test --workspace

# Build production frontend, release hook relay, and desktop binary
npm run build
cargo build --release -p nova-hook
cargo build --release -p nova

# Launch native Windows Tauri desktop app (Island + Hub + System Tray + Core Server on :47920)
.\target\debug\nova.exe

# Or run NOVA Core Engine headless (:47920)
.\target\debug\nova.exe --headless
```
