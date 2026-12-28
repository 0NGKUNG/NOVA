# NOVA History & Changelog

Timeline of NOVA from the first commit (`2026-11-25`) to `main` (`2026-12-28`, **193 commits**).

## `v0.0` — Windows Tauri App (`Nov 25 – Dec 10, 2026`)

- **`2026-11-25` (`16afb7f`..`e9cb661`)** — First commit, Tauri + WebView2 app, `nova-hook` relay, Mission Control backend, Dynamic Island UI, dual-account Gemini quota switching, and warm AGY worker pool.
- **`2026-11-26` (`15012ea`)** — Supernova intro and Dynamic Island stage polish.
- **`2026-11-27` (`392d2ff`)** — Separated NOVA CLI sessions from Antigravity desktop app hooks.
- **`2026-11-30` (`ccf08fc`, `74df0f7`)** — Native ACP client/dispatcher, live AGY models, Workspace Admin backend, and Codex multi-account switcher.
- **`2026-12-06` (`ed5ad7f`..`d3035c7`)** — Turn rewind checkpoints, live queue controls, in-island history, project archive/delete, and Windows CI.
- **`2026-12-10` (`b0c8d5d`)** — Rust dead-code cleanup and backend split.

## `v0.1` — Switch to Arch Linux & Rust (`Dec 20, 2026`)

- **`2026-12-20` (`aea5073`..`9d873ec`)** — Headless `nova-daemon` on Linux, Wayland clipboard, Hyprland focus, NDJSON event stream, and Linux hook approvals.

## `v0.2` — Monorepo & Quickshell Refactor (`Dec 27, 2026`)

- **Tag `baseline-pre-monorepo` (`710e41b`)** — Pure Rust Linux daemon with voice and memory.
- **Tag `monorepo-unified` (`37d9833`)** — Combined Quickshell UI and Rust crates into one repo.
- **Refactor — PR #1–#5 (`c703695`..`05bd423`)** — Security and protocol fixes, shared `Theme`/`Config`/`Icons`, domain-split QML services, modular `nova-daemon`, hardened C `nova-sysmon`, `install.sh`, Arch `PKGBUILD`, and CI checks.

## `v0.3.0` — Assistant Tools & Computer Use (`Dec 27, 2026`)

- **Assistant Tools — PR #6–#9 (`6ec34d5`..`b81de3c`)** — Built-in wiki + git digest, Notch control bus + voice tools, shared Voice/Chat tool engine, and speaker-reactive visualizer.
- **Desktop, Apps & Computer Use — PR #10–#12**
  - `3d61304` — `hypr_window`, `hypr_monitor`, and on-demand `see_screen` (`v0.3.0` Phase 1)
  - `7c21d7d` — `zen_browser`, `desktop_files`, `voice_notes`, and `dev_apps` (`v0.3.0` Phase 2)
  - `497ea91` — Guarded Wayland `computer_use` with approval gate and kill switch (`v0.3.0` Phase 3)
- **Tag `v0.3.0` (`11a705d`)** — Version bump and tag.
- **Fixes After `v0.3.0` (`68ebb63`..`d684f46`)** — Live WS fixes and auto-resume, ChatTab memory leak/freeze fixes, peak focus and process menu actions, mic pre-roll buffering, `0..1000` screen grid + voice confirm, and Calendar "Now" focus fix.

## `v0.3.1` — In Development (`Dec 28, 2026`)

- **`2088b2e`** — Closed-loop Computer Use (`verify`, `settle_ms`, `grid`, stale-capture guard), doc/version sync (`0.3.1`), Chat hugs content until started, Chat/Agent layout alignment (6-row slash drawers, `+` button position, margins), and updated `agy login` error messages.
- **`1b7e8ab` (HEAD)** — `rustfmt` and clippy `dead_code` fixes for green CI.
