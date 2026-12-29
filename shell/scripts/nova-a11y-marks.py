#!/usr/bin/env python3
"""Collect visible clickable UI element bounding boxes via Linux AT-SPI2.

Prints a JSON array of marks:
  [{"id": 1, "role": "push button", "name": "Play", "x": 120, "y": 40, "w": 36, "h": 36}, ...]

Fails open by printing [] on any error so NOVA can seamlessly fall back to zoom/grid.
"""

from __future__ import annotations

import argparse
import json
import sys
import time

INTERACTIVE_ROLES = {
    "push button",
    "toggle button",
    "link",
    "entry",
    "password text",
    "combo box",
    "menu item",
    "check box",
    "radio button",
    "page tab",
    "list item",
    "tree item",
    "slider",
    "spin button",
}

CONTAINER_HINTS = {
    "frame",
    "dialog",
    "window",
    "panel",
    "scroll pane",
    "document web",
    "document frame",
    "tool bar",
    "menu bar",
    "menu",
    "list",
    "tree",
    "table",
    "section",
    "group",
    "grouping",
    "filler",
    "page tab list",
    "split pane",
    "form",
    "landmark",
    "article",
    "region",
    "navigation",
    "heading",
    "paragraph",
}

MAX_DEPTH = 14
MAX_NODES = 1200
TIME_BUDGET_SEC = 1.5


def app_aliases(app_class: str) -> list[str]:
    low = app_class.strip().lower()
    if not low:
        return []
    aliases = [low]
    if "zen" in low:
        aliases.extend(["zen", "firefox"])
    elif "firefox" in low:
        aliases.extend(["firefox", "zen"])
    elif "chromium" in low or "chrome" in low:
        aliases.extend(["chromium", "chrome", "google chrome"])
    elif "brave" in low:
        aliases.extend(["brave", "chromium"])
    elif "code" in low:
        aliases.extend(["code", "visual studio code", "electron"])
    elif "discord" in low or "vesktop" in low:
        aliases.extend(["discord", "vesktop"])
    return list(dict.fromkeys(aliases))


def get_extents(node: object, atspi: object) -> tuple[int, int, int, int] | None:
    try:
        comp = node.get_component_iface()  # type: ignore[attr-defined]
        if comp is None:
            return None
        rect = comp.get_extents(atspi.CoordType.SCREEN)  # type: ignore[attr-defined]
        return int(rect.x), int(rect.y), int(rect.width), int(rect.height)
    except Exception:
        return None


def is_showing_and_visible(node: object, atspi: object) -> bool:
    try:
        ss = node.get_state_set()  # type: ignore[attr-defined]
        if ss is None:
            return False
        return bool(
            ss.contains(atspi.StateType.SHOWING)  # type: ignore[attr-defined]
            and ss.contains(atspi.StateType.VISIBLE)  # type: ignore[attr-defined]
        )
    except Exception:
        return False


def main() -> int:
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--app-class", default="")
    parser.add_argument("--win-x", type=int, default=0)
    parser.add_argument("--win-y", type=int, default=0)
    parser.add_argument("--win-w", type=int, default=1440)
    parser.add_argument("--win-h", type=int, default=900)
    parser.add_argument("--max", dest="max_marks", type=int, default=60)
    args = parser.parse_args()

    max_marks = max(1, min(120, args.max_marks))
    win_x, win_y, win_w, win_h = args.win_x, args.win_y, args.win_w, args.win_h
    if win_w <= 0 or win_h <= 0:
        print("[]", flush=True)
        return 0

    try:
        import gi

        gi.require_version("Atspi", "2.0")
        from gi.repository import Atspi
    except Exception:
        print("[]", flush=True)
        return 0

    deadline = time.monotonic() + TIME_BUDGET_SEC
    aliases = app_aliases(args.app_class)

    try:
        desktop = Atspi.get_desktop(0)
        app_count = desktop.get_child_count()
    except Exception:
        print("[]", flush=True)
        return 0

    matched_apps: list[object] = []
    fallback_apps: list[object] = []
    for i in range(app_count):
        if time.monotonic() > deadline:
            break
        try:
            app = desktop.get_child_at_index(i)
            if app is None:
                continue
            app_name = (app.get_name() or "").strip().lower()
            if aliases and any(a in app_name for a in aliases):
                matched_apps.append(app)
            else:
                fallback_apps.append(app)
        except Exception:
            continue

    target_apps = matched_apps if matched_apps else fallback_apps
    if not target_apps:
        print("[]", flush=True)
        return 0

    results: list[dict[str, object]] = []
    centers: list[tuple[float, float]] = []
    visited = 0

    for app in target_apps:
        if time.monotonic() > deadline or len(results) >= max_marks or visited >= MAX_NODES:
            break

        # Detect Wayland window-relative AT-SPI coordinates on top frame
        offset_x = 0
        offset_y = 0
        try:
            child_n = app.get_child_count()
        except Exception:
            continue

        frames: list[object] = []
        for ci in range(min(child_n, 8)):
            try:
                frame = app.get_child_at_index(ci)
                if frame is None:
                    continue
                frames.append(frame)
            except Exception:
                continue

        stack: list[tuple[object, int]] = []
        for frame in frames:
            try:
                ext = get_extents(frame, Atspi)
                if ext is not None:
                    fx, fy, _fw, _fh = ext
                    if abs(fx) <= 8 and abs(fy) <= 8 and (win_x > 12 or win_y > 12):
                        offset_x, offset_y = win_x, win_y
            except Exception:
                pass
            stack.append((frame, 0))

        while stack and time.monotonic() <= deadline and visited < MAX_NODES and len(results) < max_marks:
            node, depth = stack.pop()
            visited += 1
            if depth > MAX_DEPTH:
                continue

            try:
                role = (node.get_role_name() or "").strip().lower()
            except Exception:
                continue

            if role in INTERACTIVE_ROLES and is_showing_and_visible(node, Atspi):
                ext = get_extents(node, Atspi)
                if ext is not None:
                    rx, ry, rw, rh = ext
                    x = rx + offset_x
                    y = ry + offset_y
                    if (
                        rw >= 6
                        and rh >= 6
                        and rw <= win_w * 0.95
                        and rh <= win_h * 0.95
                        and x >= win_x - 4
                        and y >= win_y - 4
                        and x + rw <= win_x + win_w + 4
                        and y + rh <= win_y + win_h + 4
                    ):
                        cx = x + rw / 2.0
                        cy = y + rh / 2.0
                        if not any(abs(cx - px) < 12 and abs(cy - py) < 12 for px, py in centers):
                            try:
                                name = (node.get_name() or "").strip()
                            except Exception:
                                name = ""
                            name = " ".join(name.split())[:48]
                            centers.append((cx, cy))
                            results.append(
                                {
                                    "id": len(results) + 1,
                                    "role": role,
                                    "name": name,
                                    "x": x,
                                    "y": y,
                                    "w": rw,
                                    "h": rh,
                                }
                            )
                            # Do not descend heavily into leaf buttons/links
                            if role in {"push button", "toggle button", "entry", "password text", "check box", "radio button"}:
                                continue

            if depth < MAX_DEPTH and (role in CONTAINER_HINTS or role in INTERACTIVE_ROLES or depth <= 2):
                try:
                    n_children = min(node.get_child_count(), 120)
                except Exception:
                    continue
                for ci in range(n_children - 1, -1, -1):
                    if time.monotonic() > deadline:
                        break
                    try:
                        child = node.get_child_at_index(ci)
                        if child is not None:
                            stack.append((child, depth + 1))
                    except Exception:
                        continue

    print(json.dumps(results, ensure_ascii=False), flush=True)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception:
        print("[]", flush=True)
        raise SystemExit(0)
