#!/usr/bin/env python3
"""Parse and safely edit Hyprland Lua keybinds (`hl.bind(...)`) for NOVA Settings.

Subcommands:
  list   <lua_path>
  rebind <lua_path> --line <N> --old-raw-key <expr> --combo <SUPER+SHIFT+F>
  add    <lua_path> --label <Label> --combo <Combo> --cmd <Command>
  delete <lua_path> --line <N> --old-raw-key <expr>

Every write validates syntax via `luac -p` (when available), backs up to
`<lua_path>.nova.bak`, atomically replaces the target file, and runs `hyprctl reload`.
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys

CUSTOM_MARKER = "-- [NOVA Shortcut] "
CONF_CUSTOM_MARKER = "# [NOVA Shortcut] "
MOD_ORDER = ("SUPER", "CTRL", "SHIFT", "ALT")
SAFE_KEY_RE = re.compile(r"^[A-Za-z0-9_:\-]+$")
CONF_BIND_RE = re.compile(r"^(bind[elrnm]*)\s*=\s*(.+)$")


def is_conf_file(path: pathlib.Path) -> bool:
    return path.suffix.lower() == ".conf"


def extract_conf_vars(txt: str) -> tuple[str, str, str]:
    m_mod = re.search(r"^\s*\$mainMod\s*=\s*(\S+)", txt, re.M)
    main_mod = m_mod.group(1) if m_mod else "SUPER"
    m_term = re.search(r"^\s*\$terminal\s*=\s*(.+?)\s*$", txt, re.M)
    term = m_term.group(1) if m_term else "terminal"
    m_fm = re.search(r"^\s*\$fileManager\s*=\s*(.+?)\s*$", txt, re.M)
    fm = m_fm.group(1) if m_fm else "file manager"
    return main_mod, term, fm


def has_conf_main_mod_var(txt: str) -> bool:
    return re.search(r"^\s*\$mainMod\s*=\s*\S+", txt, re.M) is not None


def parse_conf_bind_line(line: str) -> tuple[str, str, str, str, str] | None:
    st = line.strip()
    if not st or st.startswith("#"):
        return None
    m = CONF_BIND_RE.match(st)
    if not m:
        return None
    bind_kw, rhs = m.group(1), m.group(2)
    parts = [p.strip() for p in rhs.split(",", 3)]
    if len(parts) < 3:
        return None
    mods_raw, key_raw, dispatcher = parts[0], parts[1], parts[2]
    params = parts[3] if len(parts) > 3 else ""
    return bind_kw, mods_raw, key_raw, dispatcher, params


def eval_conf_key_tokens(mods_raw: str, key_raw: str, main_mod: str) -> list[str]:
    expanded = mods_raw.replace("$mainMod", main_mod)
    tokens = [t.strip() for t in re.split(r"[\s+]+", expanded) if t.strip()]
    if key_raw.strip():
        tokens.append(key_raw.strip())
    return tokens


def format_conf_key_parts(mods: list[str], key: str, main_mod: str, use_var: bool) -> str:
    out_mods = ["$mainMod" if (use_var and m == main_mod) else m for m in mods]
    return f"{' '.join(out_mods)}, {key}"


def friendly_conf_meta(dispatcher: str, params: str, key_label: str, term: str, fm: str) -> tuple[str, str, str]:
    d = dispatcher.strip().lower()
    p = params.strip()
    if d == "killactive":
        return ("Windows", "Close Active Window", "Close focused window")
    if d == "togglefloating":
        return ("Windows", "Toggle Floating", "Switch tiled / floating")
    if d == "fullscreen":
        return ("Windows", "Toggle Fullscreen", "Fullscreen focused window")
    if d == "pseudo":
        return ("Windows", "Toggle Pseudo Tile", "Keep window size in dwindle")
    if d == "togglesplit":
        return ("Windows", "Toggle Split Direction", "Horizontal / vertical split")
    if d == "movefocus":
        return ("Windows", "Focus " + p.title(), "Move keyboard focus")
    if d == "swapwindow":
        return ("Windows", "Swap " + p.title(), "Swap window position")
    if d == "workspace" and p in ("e+1", "e-1"):
        return ("Workspaces", "Next Workspace" if p == "e+1" else "Previous Workspace", "Switch workspace")
    if d == "exec":
        if p == "$terminal":
            return ("System", "Open Terminal", term)
        if p == "$fileManager":
            return ("System", "Open File Manager", fm)
        return friendly_meta(p, key_label, term, fm)
    if d == "exit":
        return ("System", "Exit Hyprland", "Log out of session")
    return friendly_meta(f"{dispatcher} {params}".strip(), key_label, term, fm)


def fail(message: str, code: int = 1) -> int:
    print(json.dumps({"ok": False, "error": message}))
    return code


def extract_lua_vars(txt: str) -> tuple[str, str, str]:
    m_mod = re.search(r'local\s+mainMod\s*=\s*"([^"]+)"', txt)
    main_mod = m_mod.group(1) if m_mod else "SUPER"
    m_term = re.search(r'local\s+terminal\s*=\s*"([^"]+)"', txt)
    term = m_term.group(1) if m_term else "terminal"
    m_fm = re.search(r'local\s+fileManager\s*=\s*"([^"]+)"', txt)
    fm = m_fm.group(1) if m_fm else "file manager"
    return main_mod, term, fm


def has_main_mod_var(txt: str) -> bool:
    return re.search(r'local\s+mainMod\s*=\s*"[^"]+"', txt) is not None


def eval_lua_key_expr(raw_key: str, main_mod: str) -> list[str]:
    """Properly evaluate simple Lua concat expressions like `mainMod .. " + SHIFT + V"`."""
    parts: list[str] = []
    for seg in raw_key.split(".."):
        s = seg.strip()
        if not s:
            continue
        if s == "mainMod":
            parts.append(main_mod)
        elif len(s) >= 2 and ((s[0] == '"' and s[-1] == '"') or (s[0] == "'" and s[-1] == "'")):
            parts.append(s[1:-1])
        else:
            parts.append(s.strip("\"'"))
    joined = "".join(parts)
    tokens = [t.strip().strip("\"'") for t in joined.split("+")]
    return [t for t in tokens if t]


def split_bind_args(line: str) -> tuple[int, int, str, str] | None:
    """Locate the first argument span `(start, end, raw_key, rhs)` inside `hl.bind(...)`."""
    idx = line.find("hl.bind(")
    if idx < 0:
        return None
    arg_start = idx + len("hl.bind(")
    depth = 0
    in_str: str | None = None
    escaped = False
    comma_pos = -1
    close_pos = -1
    # Track Lua long bracket strings [[ ... ]] simply
    i = arg_start
    n = len(line)
    while i < n:
        ch = line[i]
        if in_str is not None:
            if in_str == "[":
                if ch == "]" and i + 1 < n and line[i + 1] == "]":
                    in_str = None
                    i += 2
                    continue
                i += 1
                continue
            if escaped:
                escaped = False
                i += 1
                continue
            if ch == "\\":
                escaped = True
                i += 1
                continue
            if ch == in_str:
                in_str = None
            i += 1
            continue

        if ch in ('"', "'"):
            in_str = ch
        elif ch == "[" and i + 1 < n and line[i + 1] == "[":
            in_str = "["
            i += 2
            continue
        elif ch == "(":
            depth += 1
        elif ch == ")":
            if depth == 0:
                close_pos = i
                break
            depth -= 1
        elif ch == "," and depth == 0 and comma_pos < 0:
            comma_pos = i
        i += 1

    if comma_pos < 0 or close_pos < 0 or comma_pos <= arg_start:
        return None
    raw_key = line[arg_start:comma_pos].strip()
    rhs = line[comma_pos + 1 : close_pos].strip()
    return arg_start, comma_pos, raw_key, rhs


def friendly_meta(expr: str, key_label: str, term: str, fm: str) -> tuple[str, str, str]:
    low = expr.lower()
    if "island toggle agents" in low:
        return ("NOVA", "Toggle Agents Tab", "Open or close Agents cockpit")
    if "island toggle chat" in low:
        return ("NOVA", "Toggle Chat Tab", "Open or close Quick Chat")
    if "island toggle clip" in low:
        return ("NOVA", "Toggle Clipboard", "Open clipboard history")
    if "island toggle search" in low:
        return ("NOVA", "Toggle Search / Launcher", "Search apps, files & settings")
    if "island toggle windows" in low:
        return ("NOVA", "Window Switcher", "Switch open windows")
    if "island overview" in low:
        return ("NOVA", "Workspace Overview", "Open visual workspace & window overview")
    if "island toggle focus" in low:
        return ("NOVA", "Toggle Focus Tab", "Timer and tasks")
    if "island toggle notifs" in low:
        return ("NOVA", "Toggle Notifications", "Open notification inbox")
    if "island toggle system" in low:
        return ("NOVA", "Toggle System Panel", "Quick controls & calendar")
    if "island toggle power" in low:
        return ("NOVA", "Toggle Power Menu", "Lock, sleep, reboot or shutdown")
    if "island close" in low:
        return ("NOVA", "Close NOVA Notch", "Dismiss open island panel")
    if "island capture screen" in low:
        return ("NOVA", "Capture Full Screen", "Open NOVA Capture in screen mode")
    if "island capture record" in low:
        return ("NOVA", "Screen Record", "Open NOVA Capture in record mode")
    if "island capture" in low:
        return ("NOVA", "Capture / Record HUD", "Open NOVA notch capture & record picker")
    if "nova-voice live" in low:
        return ("NOVA", "Live Voice Toggle", "Start or stop Live Voice")
    if "prompt accept" in low:
        return ("NOVA", "Accept Pending Prompt", "Approve urgent card action")
    if "prompt reject" in low:
        return ("NOVA", "Reject Pending Prompt", "Deny urgent card action")
    if "prompt source" in low:
        return ("NOVA", "Inspect Prompt Source", "Jump to requesting agent")
    if "window.close" in low:
        return ("Windows", "Close Active Window", "Close focused window")
    if "window.float" in low:
        return ("Windows", "Toggle Floating", "Switch tiled / floating")
    if "window.fullscreen" in low:
        return ("Windows", "Toggle Fullscreen", "Fullscreen focused window")
    if "window.pseudo" in low:
        return ("Windows", "Toggle Pseudo Tile", "Keep window size in dwindle")
    if "togglesplit" in low:
        return ("Windows", "Toggle Split Direction", "Horizontal / vertical split")
    if "focus({ direction" in low:
        d = re.search(r'direction\s*=\s*"([^"]+)"', expr)
        return ("Windows", "Focus " + (d.group(1).title() if d else "Window"), "Move keyboard focus")
    if "window.swap" in low:
        d = re.search(r'direction\s*=\s*"([^"]+)"', expr)
        return ("Windows", "Swap " + (d.group(1).title() if d else "Window"), "Swap window position")
    if "mouse:272" in key_label:
        return ("Windows", "Move Window (Drag)", "Hold left mouse button")
    if "mouse:273" in key_label:
        return ("Windows", "Resize Window (Drag)", "Hold right mouse button")
    if 'workspace = "e+1"' in expr:
        return ("Workspaces", "Next Workspace", "Scroll down on desktop")
    if 'workspace = "e-1"' in expr:
        return ("Workspaces", "Previous Workspace", "Scroll up on desktop")
    if "wpctl set-volume" in low and "+" in expr:
        return ("Media", "Volume Up", "Increase output volume 5%")
    if "wpctl set-volume" in low and "-" in expr:
        return ("Media", "Volume Down", "Decrease output volume 5%")
    if "audio_sink@ toggle" in low:
        return ("Media", "Mute Speakers", "Toggle default output mute")
    if "audio_source@ toggle" in low:
        return ("Media", "Mute Microphone", "Toggle default mic mute")
    if "brightnessctl" in low and "+" in expr:
        return ("Media", "Brightness Up", "Increase backlight 5%")
    if "brightnessctl" in low and "-" in expr:
        return ("Media", "Brightness Down", "Decrease backlight 5%")
    if "playerctl next" in low:
        return ("Media", "Next Track", "Skip forward media")
    if "playerctl prev" in low:
        return ("Media", "Previous Track", "Skip backward media")
    if "playerctl play-pause" in low:
        return ("Media", "Play / Pause", "Toggle media playback")
    if "hyprlock" in low:
        return ("System", "Lock Screen", "Run hyprlock")
    if "hyprshutdown" in low or "dsp.exit" in low:
        return ("System", "Exit Hyprland", "Log out of session")
    if "grim" in low and "slurp" in low and "last_capture_path" in low:
        return ("System", "Capture Region (Save)", "Save & copy screenshot")
    if "grim" in low and "slurp" in low:
        return ("System", "Capture Region", "Copy screenshot region")
    if "grim" in low:
        return ("System", "Capture Full Screen", "Copy full display screenshot")
    if "exec_cmd(terminal)" in expr:
        return ("System", "Open Terminal", term)
    if "exec_cmd(fileManager)" in expr:
        return ("System", "Open File Manager", fm)
    if "waybar" in low:
        return ("System", "Restart Waybar", "Reload legacy bar")
    clean = re.sub(r"\s+", " ", expr).strip()
    return ("System", key_label, clean[:80])


def extract_exec_cmd_preview(rhs: str) -> str:
    m = re.search(r'hl\.dsp\.exec_cmd\(\s*"((?:\\.|[^"\\])*)"\s*\)', rhs)
    if m:
        raw = m.group(1)
        return raw.replace('\\"', '"').replace("\\\\", "\\")
    return re.sub(r"\s+", " ", rhs).strip()[:80]


def normalize_combo(combo: str) -> tuple[list[str], str]:
    raw_tokens = [t.strip() for t in combo.split("+") if t.strip()]
    if not raw_tokens:
        raise ValueError("Key combination cannot be empty.")
    mods: list[str] = []
    key = ""
    for tok in raw_tokens:
        up = tok.upper()
        if up in ("SUPER", "META", "WIN", "LOGO"):
            if "SUPER" not in mods:
                mods.append("SUPER")
        elif up in ("CTRL", "CONTROL"):
            if "CTRL" not in mods:
                mods.append("CTRL")
        elif up == "SHIFT":
            if "SHIFT" not in mods:
                mods.append("SHIFT")
        elif up == "ALT":
            if "ALT" not in mods:
                mods.append("ALT")
        else:
            key = tok
    if not key:
        raise ValueError("Pick a main key (e.g. Q, Space, Return, F10).")
    if not SAFE_KEY_RE.match(key):
        raise ValueError(f"Invalid key name '{key}'.")
    ordered_mods = [m for m in MOD_ORDER if m in mods]
    return ordered_mods, key


def format_lua_key_expr(mods: list[str], key: str, main_mod: str, use_main_mod_var: bool) -> str:
    if use_main_mod_var and main_mod in mods:
        rest = [m for m in mods if m != main_mod]
        suffix = " + ".join(rest + [key])
        return f'mainMod .. " + {suffix}"'
    combo_str = " + ".join(mods + [key])
    return f'"{combo_str}"'


def lua_escape_double_quoted(val: str) -> str:
    return val.replace("\\", "\\\\").replace('"', '\\"')


def safe_write_and_reload(cfg_path: pathlib.Path, new_text: str) -> str | None:
    tmp_path = cfg_path.with_name(cfg_path.name + ".nova-tmp")
    bak_path = cfg_path.with_name(cfg_path.name + ".nova.bak")
    tmp_path.write_text(new_text, encoding="utf-8")
    try:
        if not is_conf_file(cfg_path):
            luac = shutil.which("luac")
            if luac:
                res = subprocess.run([luac, "-p", str(tmp_path)], capture_output=True, text=True, timeout=5)
                if res.returncode != 0:
                    err = (res.stderr or res.stdout or "Lua syntax error").strip()
                    return f"Syntax check failed (config untouched): {err}"
        if cfg_path.is_file():
            shutil.copy2(cfg_path, bak_path)
        os.replace(tmp_path, cfg_path)
    finally:
        if tmp_path.exists():
            try:
                tmp_path.unlink()
            except OSError:
                pass

    if shutil.which("hyprctl"):
        try:
            subprocess.run(["hyprctl", "reload"], capture_output=True, text=True, timeout=4)
        except Exception:
            pass
    return None


def cmd_list(lua_path: pathlib.Path) -> int:
    items: list[dict[str, object]] = []
    main_mod = "SUPER"
    if lua_path.is_file() and is_conf_file(lua_path):
        txt = lua_path.read_text(encoding="utf-8", errors="replace")
        main_mod, term, fm = extract_conf_vars(txt)
        lines = txt.splitlines()
        for idx, line in enumerate(lines, start=1):
            parsed = parse_conf_bind_line(line)
            if not parsed:
                continue
            _kw, mods_raw, key_raw, dispatcher, params = parsed
            tokens = eval_conf_key_tokens(mods_raw, key_raw, main_mod)
            if not tokens:
                continue
            k_label = " + ".join(tokens)
            raw_key = f"{mods_raw}, {key_raw}"
            prev_line = lines[idx - 2].strip() if idx >= 2 else ""
            is_custom = prev_line.startswith(CONF_CUSTOM_MARKER)
            if is_custom:
                label = prev_line[len(CONF_CUSTOM_MARKER) :].strip() or k_label
                cmd_desc = params if dispatcher.lower() == "exec" else f"{dispatcher} {params}".strip()
                cat = "NOVA" if "qs -c nova" in cmd_desc.lower() else "System"
                title = label
            else:
                cat, title, cmd_desc = friendly_conf_meta(dispatcher, params, k_label, term, fm)
            editable = not any(t.startswith("mouse:") for t in tokens)
            items.append(
                {
                    "category": cat,
                    "title": title,
                    "command": cmd_desc,
                    "keys": tokens,
                    "rawRule": line.strip(),
                    "rawKey": raw_key,
                    "lineNo": idx,
                    "editable": editable,
                    "custom": is_custom,
                }
            )
    elif lua_path.is_file():
        txt = lua_path.read_text(encoding="utf-8", errors="replace")
        main_mod, term, fm = extract_lua_vars(txt)
        lines = txt.splitlines()
        for idx, line in enumerate(lines, start=1):
            st = line.strip()
            if not st or st.startswith("--"):
                continue
            if "hl.bind(" not in st or ".. key" in st:
                continue
            parsed = split_bind_args(line)
            if not parsed:
                continue
            _start, _end, raw_key, rhs = parsed
            tokens = eval_lua_key_expr(raw_key, main_mod)
            if not tokens:
                continue
            k_label = " + ".join(tokens)
            prev_line = lines[idx - 2].strip() if idx >= 2 else ""
            is_custom = prev_line.startswith(CUSTOM_MARKER)
            if is_custom:
                label = prev_line[len(CUSTOM_MARKER) :].strip() or k_label
                cmd_preview = extract_exec_cmd_preview(rhs)
                cat = "NOVA" if "qs -c nova" in cmd_preview.lower() else "System"
                title = label
                cmd_desc = cmd_preview
            else:
                cat, title, cmd_desc = friendly_meta(rhs, k_label, term, fm)
            editable = not any(t.startswith("mouse:") for t in tokens)
            items.append(
                {
                    "category": cat,
                    "title": title,
                    "command": cmd_desc,
                    "keys": tokens,
                    "rawRule": st,
                    "rawKey": raw_key,
                    "lineNo": idx,
                    "editable": editable,
                    "custom": is_custom,
                }
            )
    if lua_path.is_file():
        items.append(
            {
                "category": "Workspaces",
                "title": "Switch Workspace (1–10)",
                "command": "Focus workspace 1 through 0",
                "keys": [main_mod, "1..0"],
                "rawRule": f"{main_mod} + 1..0 -> focus workspace",
                "rawKey": "",
                "lineNo": 0,
                "editable": False,
                "custom": False,
            }
        )
        items.append(
            {
                "category": "Workspaces",
                "title": "Move Window to Workspace",
                "command": "Send focused window to workspace 1–10",
                "keys": [main_mod, "SHIFT", "1..0"],
                "rawRule": f"{main_mod} + SHIFT + 1..0 -> move window",
                "rawKey": "",
                "lineNo": 0,
                "editable": False,
                "custom": False,
            }
        )

    for title, desc, keys, raw in (
        ("Toggle Settings Sidebar", "Expand / collapse NOVA Settings sidebar", ["Ctrl", "B"], "NOVA Settings: Ctrl + B"),
        ("Search Settings", "Focus NOVA Settings search field", ["Ctrl", "K"], "NOVA Settings: Ctrl + K"),
        ("Back / Close Settings", "Step back to hub or close window", ["Escape"], "NOVA Settings: Escape"),
    ):
        items.append(
            {
                "category": "NOVA",
                "title": title,
                "command": desc,
                "keys": keys,
                "rawRule": raw,
                "rawKey": "",
                "lineNo": 0,
                "editable": False,
                "custom": False,
            }
        )

    print(json.dumps(items, ensure_ascii=False))
    return 0


def cmd_rebind(lua_path: pathlib.Path, line_no: int, old_raw_key: str, combo: str) -> int:
    if not lua_path.is_file():
        return fail(f"Config file not found: {lua_path}")
    try:
        mods, key = normalize_combo(combo)
    except ValueError as e:
        return fail(str(e))

    txt = lua_path.read_text(encoding="utf-8", errors="replace")
    lines = txt.splitlines(keepends=True)
    if line_no < 1 or line_no > len(lines):
        return fail(f"Line {line_no} is out of range.")

    orig = lines[line_no - 1]
    if is_conf_file(lua_path):
        main_mod, _term, _fm = extract_conf_vars(txt)
        use_var = has_conf_main_mod_var(txt)
        parsed_c = parse_conf_bind_line(orig)
        if not parsed_c:
            return fail(f"Line {line_no} is not a valid bind line.")
        bind_kw, mods_raw, key_raw, dispatcher, params = parsed_c
        if f"{mods_raw}, {key_raw}" != old_raw_key.strip():
            return fail("Keybind changed on disk — click Refresh and try again.")
        new_key_parts = format_conf_key_parts(mods, key, main_mod, use_var)
        tail = f", {params}" if params else ""
        eol = "\n" if orig.endswith("\n") else ""
        lines[line_no - 1] = f"{bind_kw} = {new_key_parts}, {dispatcher}{tail}{eol}"
    else:
        main_mod, _term, _fm = extract_lua_vars(txt)
        use_var = has_main_mod_var(txt)
        parsed = split_bind_args(orig)
        if not parsed:
            return fail(f"Line {line_no} is not a valid hl.bind() entry.")
        arg_start, comma_pos, current_raw_key, _rhs = parsed
        if current_raw_key != old_raw_key.strip():
            return fail("Keybind changed on disk — click Refresh and try again.")

        new_lua_key = format_lua_key_expr(mods, key, main_mod, use_var)
        lines[line_no - 1] = orig[:arg_start] + new_lua_key + orig[comma_pos:]
    err = safe_write_and_reload(lua_path, "".join(lines))
    if err:
        return fail(err)
    pretty = " + ".join(mods + [key])
    print(json.dumps({"ok": True, "message": f"Rebound to {pretty} & reloaded Hyprland"}))
    return 0


def cmd_add(lua_path: pathlib.Path, label: str, combo: str, cmd: str) -> int:
    if not lua_path.is_file():
        return fail(f"Config file not found: {lua_path}")
    clean_label = label.strip().replace("\r", " ").replace("\n", " ").replace("\0", "")
    clean_cmd = cmd.strip().replace("\r", " ").replace("\n", " ").replace("\0", "")
    if not clean_label:
        return fail("Enter a label for the shortcut.")
    if not clean_cmd:
        return fail("Enter a command to run.")
    try:
        mods, key = normalize_combo(combo)
    except ValueError as e:
        return fail(str(e))

    txt = lua_path.read_text(encoding="utf-8", errors="replace")
    sep = "" if txt.endswith("\n\n") else ("\n" if txt.endswith("\n") else "\n\n")
    if is_conf_file(lua_path):
        main_mod, _term, _fm = extract_conf_vars(txt)
        use_var = has_conf_main_mod_var(txt)
        key_parts = format_conf_key_parts(mods, key, main_mod, use_var)
        block = f"{sep}{CONF_CUSTOM_MARKER}{clean_label}\nbind = {key_parts}, exec, {clean_cmd}\n"
    else:
        main_mod, _term, _fm = extract_lua_vars(txt)
        use_var = has_main_mod_var(txt)
        new_lua_key = format_lua_key_expr(mods, key, main_mod, use_var)
        escaped_cmd = lua_escape_double_quoted(clean_cmd)
        block = f'{sep}{CUSTOM_MARKER}{clean_label}\nhl.bind({new_lua_key}, hl.dsp.exec_cmd("{escaped_cmd}"))\n'
    err = safe_write_and_reload(lua_path, txt + block)
    if err:
        return fail(err)
    pretty = " + ".join(mods + [key])
    print(json.dumps({"ok": True, "message": f"Added '{clean_label}' ({pretty}) & reloaded"}))
    return 0


def cmd_delete(lua_path: pathlib.Path, line_no: int, old_raw_key: str) -> int:
    if not lua_path.is_file():
        return fail(f"Config file not found: {lua_path}")
    txt = lua_path.read_text(encoding="utf-8", errors="replace")
    lines = txt.splitlines(keepends=True)
    if line_no < 2 or line_no > len(lines):
        return fail(f"Line {line_no} cannot be deleted.")
    prev = lines[line_no - 2].strip()
    if is_conf_file(lua_path):
        if not prev.startswith(CONF_CUSTOM_MARKER):
            return fail("Only custom shortcuts added in NOVA Settings can be deleted.")
        parsed_c = parse_conf_bind_line(lines[line_no - 1])
        if not parsed_c or f"{parsed_c[1]}, {parsed_c[2]}" != old_raw_key.strip():
            return fail("Keybind changed on disk — click Refresh and try again.")
    else:
        if not prev.startswith(CUSTOM_MARKER):
            return fail("Only custom shortcuts added in NOVA Settings can be deleted.")
        parsed = split_bind_args(lines[line_no - 1])
        if not parsed or parsed[2] != old_raw_key.strip():
            return fail("Keybind changed on disk — click Refresh and try again.")
    del lines[line_no - 2 : line_no]
    err = safe_write_and_reload(lua_path, "".join(lines))
    if err:
        return fail(err)
    print(json.dumps({"ok": True, "message": "Deleted custom shortcut & reloaded Hyprland"}))
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Hyprland Lua keybind manager")
    sub = parser.add_subparsers(dest="action", required=True)

    p_list = sub.add_parser("list")
    p_list.add_argument("lua_path")

    p_rebind = sub.add_parser("rebind")
    p_rebind.add_argument("lua_path")
    p_rebind.add_argument("--line", type=int, required=True)
    p_rebind.add_argument("--old-raw-key", required=True)
    p_rebind.add_argument("--combo", required=True)

    p_add = sub.add_parser("add")
    p_add.add_argument("lua_path")
    p_add.add_argument("--label", required=True)
    p_add.add_argument("--combo", required=True)
    p_add.add_argument("--cmd", required=True)

    p_del = sub.add_parser("delete")
    p_del.add_argument("lua_path")
    p_del.add_argument("--line", type=int, required=True)
    p_del.add_argument("--old-raw-key", required=True)

    args = parser.parse_args()
    lua_path = pathlib.Path(args.lua_path)

    if args.action == "list":
        return cmd_list(lua_path)
    if args.action == "rebind":
        return cmd_rebind(lua_path, args.line, args.old_raw_key, args.combo)
    if args.action == "add":
        return cmd_add(lua_path, args.label, args.combo, args.cmd)
    if args.action == "delete":
        return cmd_delete(lua_path, args.line, args.old_raw_key)
    return fail(f"Unknown action: {args.action}")


if __name__ == "__main__":
    raise SystemExit(main())
