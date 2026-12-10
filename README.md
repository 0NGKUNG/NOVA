# NOVA

A lightweight Windows desktop companion and Dynamic Island for managing AI coding agents, quick chat, clipboard/file staging, calendar, focus timer, and local dev tools. Built with **Tauri v2 (Rust)**, **React 19**, and **TypeScript**.

## Features

- **Dynamic Island** — Sits at the top center of your screen and expands on hover or click. Supports pinning, auto-hide in fullscreen apps, hiding from screen shares, and auto keep-awake.
- **Agents** — Manage Antigravity (`agy`), Codex (`codex`), and Claude Code (`claude`) from one place. Includes multi-account profiles, live tool approvals (`nova-hook.exe`), inline diffs, turn rewind, message queue, past CLI history, and isolated Git worktrees.
- **Chat** — Fast multi-provider chat (Gemini, Anthropic, OpenAI, Groq, OpenRouter, Ollama/LM Studio, or local CLI relay) with image and file attachments.
- **Shelf** — Clipboard history and file drop tray with click-to-select batch actions, Quick-View preview, send to Agents or Chat, and native Windows drag-out.
- **Calendar & Focus** — Repeating events with reminders, a Pomodoro focus timer, and a unified notifications inbox.
- **Dev** — View and run project scripts, inspect open ports, control Docker containers, check Git status/diffs/worktrees, and track GitHub Actions.
- **Tools & Security** — Vision Snip screen capture, Settings Hub, and a local-only server on port `47920` with token authentication.

## Requirements

- **Windows 10 / 11** with Microsoft Edge WebView2 (included on Windows 11)
- **Rust** (stable toolchain with `cargo`) and **Visual Studio C++ Build Tools**
- **Node.js 20+** and `npm`
- **Optional CLIs**: `agy`, `codex`, or `claude` for Agents; `git`, `docker`, and `gh` for Dev tools

## Commands

```powershell
# Install frontend dependencies
npm install

# Run in dev mode
npm run tauri dev

# Run checks and tests
npx tsc --noEmit
npm test
cargo test --workspace

# Build production binaries
npm run build
cargo build --release -p nova-hook
cargo build --release -p nova

# Run desktop app (or headless server only on :47920)
.\target\release\nova.exe
.\target\release\nova.exe --headless
```
