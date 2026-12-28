# NOVA Timeline & Changelog

Full development timeline from the initial commit (`2026-11-25`) to current `main` (`2026-12-28`, **193 commits**).

## Era 1 — Windows Tauri App (`Nov 25 – Dec 10, 2026`)

- **`2026-11-25` (`16afb7f`..`e9cb661`)** — Initial commit, Tauri + WebView2 desktop app, `nova-hook` fail-open relay, Mission Control backend, Dynamic Island UI, dual-account Gemini quota switching, and warm AGY worker pool.
- **`2026-11-26` (`15012ea`)** — Supernova intro and Dynamic Island stage polish.
- **`2026-11-27` (`392d2ff`)** — Isolated NOVA CLI sessions from Antigravity desktop app hooks.
- **`2026-11-30` (`ccf08fc`, `74df0f7`)** — Native ACP client/dispatcher, live AGY models, Workspace Admin backend, and Codex multi-account switcher.
- **`2026-12-06` (`ed5ad7f`..`d3035c7`)** — Turn rewind checkpoints, live queue controls, in-island history, project archive/delete, and Windows CI workflow.
- **`2026-12-10` (`b0c8d5d`)** — Rust dead-code cleanup and backend monolith split.

## Era 2 — Switch to Arch Linux & Pure Rust (`Dec 20, 2026`)

- **`2026-12-20` (`aea5073`..`9d873ec`)** — Headless `nova-daemon` on Linux, Wayland clipboard, Hyprland focus, NDJSON event stream, and Linux hook approvals/risk rules.

## Era 3 — Monorepo, Quickshell & `v0.3.0` (`Dec 27, 2026` — 88 commits)

- **Tag: `baseline-pre-monorepo` (`710e41b`)** — Pure Rust Linux daemon with voice and memory.
- **Tag: `monorepo-unified` (`37d9833`)** — Unified Quickshell UI and Rust crates into one NOVA monorepo.
- **Full Modular Refactor — PR #1–#5 (`c703695`..`05bd423`)** — Security/protocol fixes, unified `Theme`/`Config`/`Icons`, domain-isolated QML singletons, modular `nova-daemon`, hardened C `nova-sysmon`, portable `install.sh`, Arch `PKGBUILD`, and strict CI (`fmt`, `clippy`, `lint`, JS tests).
- **Self-Aware Assistant — PR #6–#9 (`6ec34d5`..`b81de3c`)** — Self-wiki + live git digest, unified Notch control bus + grouped voice tools, shared Voice + Chat tool engine, and speaker-reactive voice visualizer.
- **Desktop, Apps & Computer Use — PR #10–#12**
  - `3d61304` — `hypr_window`, `hypr_monitor`, and on-demand `see_screen` (`v0.3.0` Phase 1)
  - `7c21d7d` — `zen_browser`, `desktop_files`, `voice_notes`, and `dev_apps` (`v0.3.0` Phase 2)
  - `497ea91` — Guarded Wayland `computer_use` with approval gate and kill switch (`v0.3.0` Phase 3)
- **Tag: `v0.3.0` (`11a705d`)** — Version bump and tag.
- **Post-`v0.3.0` Stabilization (`68ebb63`..`d684f46`)** — Live WS fixes and auto-resume, ChatTab memory leak/freeze fixes, peak focus and process menu actions, mic pre-roll buffering, `0..1000` screen grid + voice confirm, and Calendar "Now" focus fix.

## Era 4 — `v0.3.1` in Development (`Dec 28, 2026`)

- **`2088b2e`** — Closed-loop Computer Use (`verify`, `settle_ms`, `grid`, stale-capture guard), doc/version sync (`0.3.1`), Chat hugs content until started, Chat/Agent layout alignment (6-row slash drawers, `+` button position, margins), and stale `agy login` messages fixed.
- **`1b7e8ab` (HEAD)** — `rustfmt` and clippy `dead_code` fixes for green CI.
