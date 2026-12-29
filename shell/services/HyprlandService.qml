pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Centralized, input-validated Hyprland Lua/classic dispatcher and window tracker.
Singleton {
    id: root

    property string lastActiveWindowAddr: ""
    property int lastActiveWorkspaceId: 0
    property string wallpaperPath: ""
    property double _lastWallpaperCheckMs: 0
    property string _followUpFocusAddr: ""
    property int _followUpFocusWsId: 0

    Process {
        id: wallpaperProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const p = String(this.text || "").trim().split("\n")[0].trim();
                if (p && p !== root.wallpaperPath) {
                    root.wallpaperPath = p;
                }
            }
        }
    }

    function refreshWallpaper(monitorName, force) {
        if (wallpaperProc.running) return;
        const now = Date.now();
        if (!force && root.wallpaperPath.length > 0 && (now - root._lastWallpaperCheckMs) < 30000) {
            return;
        }
        root._lastWallpaperCheckMs = now;
        const mon = String(monitorName || "").replace(/[^A-Za-z0-9._-]/g, "");
        wallpaperProc.command = [
            "sh", "-c",
            "mon=\"$1\"\n" +
            "if command -v hyprctl >/dev/null 2>&1; then\n" +
            "  out=$(hyprctl hyprpaper listactive 2>/dev/null)\n" +
            "  if [ -n \"$out\" ]; then\n" +
            "    if [ -n \"$mon\" ]; then\n" +
            "      p=$(printf '%s\\n' \"$out\" | awk -F': ' -v m=\"$mon\" '$1==m{print substr($0, length($1)+3); exit}')\n" +
            "    fi\n" +
            "    [ -z \"$p\" ] && p=$(printf '%s\\n' \"$out\" | head -n1 | sed 's/^[^:]*: //')\n" +
            "    [ -f \"$p\" ] && { printf '%s\\n' \"$p\"; exit 0; }\n" +
            "  fi\n" +
            "fi\n" +
            "for tool in swww awww; do\n" +
            "  if command -v \"$tool\" >/dev/null 2>&1; then\n" +
            "    p=$(\"$tool\" query 2>/dev/null | sed -n 's/.*image: //p' | head -n1)\n" +
            "    [ -f \"$p\" ] && { printf '%s\\n' \"$p\"; exit 0; }\n" +
            "  fi\n" +
            "done\n" +
            "cfg=\"${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprpaper.conf\"\n" +
            "if [ -f \"$cfg\" ]; then\n" +
            "  p=$(sed -n 's/^[[:space:]]*path[[:space:]]*=[[:space:]]*//p' \"$cfg\" | head -n1)\n" +
            "  [ -z \"$p\" ] && p=$(sed -n 's/^[[:space:]]*wallpaper[[:space:]]*=[[:space:]]*[^,]*,[[:space:]]*//p' \"$cfg\" | head -n1)\n" +
            "  p=$(printf '%s' \"$p\" | sed \"s|^~|$HOME|\")\n" +
            "  [ -f \"$p\" ] && { printf '%s\\n' \"$p\"; exit 0; }\n" +
            "fi\n",
            "nova-wallpaper",
            mon
        ];
        wallpaperProc.running = true;
    }

    function normalizeAddr(raw) {
        const s = String(raw || "").trim();
        if (!s) return "";
        const withPrefix = s.indexOf("0x") === 0 ? s : ("0x" + s);
        return /^0x[0-9a-fA-F]+$/.test(withPrefix) ? withPrefix : "";
    }

    function addressOfToplevel(tl) {
        if (!tl) return "";
        const ipc = tl.lastIpcObject || {};
        if (ipc.address) return normalizeAddr(ipc.address);
        if (tl.address) return normalizeAddr(tl.address);
        return "";
    }

    function workspaceIdOfToplevel(tl) {
        return (tl && tl.workspace && tl.workspace.id > 0) ? tl.workspace.id : 0;
    }

    function currentActiveToplevel() {
        if (Hyprland.activeToplevel && addressOfToplevel(Hyprland.activeToplevel).length > 0) {
            return Hyprland.activeToplevel;
        }
        const list = Hyprland.toplevels.values;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].activated && addressOfToplevel(list[i]).length > 0) {
                return list[i];
            }
        }
        return null;
    }

    function dispatchWorkspace(wsId) {
        const id = Math.floor(Number(wsId || 0));
        if (!(id > 0)) return;
        followUpFocusTimer.stop();
        root._followUpFocusAddr = "";
        root._followUpFocusWsId = 0;
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.focus({ workspace = " + id + " })");
        } else {
            Hyprland.dispatch("workspace " + id);
        }
    }

    function dispatchWorkspaceStep(dir) {
        if (dir !== "e-1" && dir !== "e+1") return;
        followUpFocusTimer.stop();
        root._followUpFocusAddr = "";
        root._followUpFocusWsId = 0;
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + dir + "\" })");
        } else {
            Hyprland.dispatch("workspace " + dir);
        }
    }

    function dispatchFocusAddress(addr) {
        const cleanAddr = normalizeAddr(addr);
        if (!cleanAddr) return false;
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + cleanAddr + "\" })");
        } else {
            Hyprland.dispatch("focuswindow address:" + cleanAddr);
        }
        return true;
    }

    function dispatchMoveWindowToWorkspace(addr, wsId, silent, preserveCursor) {
        const cleanAddr = normalizeAddr(addr);
        const id = Math.floor(Number(wsId || 0));
        if (!cleanAddr || !(id > 0)) return false;
        const silentBool = silent ? "true" : "false";
        const classicCmd = (silent ? "movetoworkspacesilent " : "movetoworkspace ") + id + ",address:" + cleanAddr;
        if (preserveCursor) {
            if (Hyprland.usingLua) {
                const lua = "local p = hl.get_cursor_pos(); hl.dispatch(hl.dsp.window.move({ workspace = " + id + ", silent = " + silentBool + ", window = \"address:" + cleanAddr + "\" })); if p then local x, y = p.x or p[1], p.y or p[2]; if x and y then hl.dispatch(hl.dsp.cursor.move({ x = math.floor(x), y = math.floor(y) })) end end";
                Quickshell.execDetached(["hyprctl", "eval", lua]);
            } else {
                Quickshell.execDetached([
                    "sh", "-c",
                    "cmd=\"$1\"; pos=$(hyprctl cursorpos 2>/dev/null | tr -d ','); set -- $pos; " +
                    "if [ -n \"$1\" ] && [ -n \"$2\" ]; then " +
                    "hyprctl --batch \"dispatch $cmd ; dispatch movecursor $1 $2\" >/dev/null 2>&1; " +
                    "else hyprctl dispatch \"$cmd\" >/dev/null 2>&1; fi",
                    "nova-move-keep-cursor",
                    classicCmd
                ]);
            }
            return true;
        }
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.window.move({ workspace = " + id + ", silent = " + silentBool + ", window = \"address:" + cleanAddr + "\" })");
        } else {
            Hyprland.dispatch(classicCmd);
        }
        return true;
    }

    function dispatchCloseAddress(addr, preserveCursor) {
        const cleanAddr = normalizeAddr(addr);
        if (!cleanAddr) return false;
        const classicCmd = "closewindow address:" + cleanAddr;
        if (preserveCursor) {
            if (Hyprland.usingLua) {
                const lua = "local p = hl.get_cursor_pos(); hl.dispatch(hl.dsp.window.close({ window = \"address:" + cleanAddr + "\" })); if p then local x, y = p.x or p[1], p.y or p[2]; if x and y then hl.dispatch(hl.dsp.cursor.move({ x = math.floor(x), y = math.floor(y) })) end end";
                Quickshell.execDetached(["hyprctl", "eval", lua]);
            } else {
                Quickshell.execDetached([
                    "sh", "-c",
                    "cmd=\"$1\"; pos=$(hyprctl cursorpos 2>/dev/null | tr -d ','); set -- $pos; " +
                    "if [ -n \"$1\" ] && [ -n \"$2\" ]; then " +
                    "hyprctl --batch \"dispatch $cmd ; dispatch movecursor $1 $2\" >/dev/null 2>&1; " +
                    "else hyprctl dispatch \"$cmd\" >/dev/null 2>&1; fi",
                    "nova-close-keep-cursor",
                    classicCmd
                ]);
            }
            return true;
        }
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.window.close({ window = \"address:" + cleanAddr + "\" })");
        } else {
            Hyprland.dispatch(classicCmd);
        }
        return true;
    }

    function dispatchMonitorLua(lua) {
        if (!lua) return;
        Quickshell.execDetached(["hyprctl", "eval", String(lua)]);
    }

    function dispatchMonitorConf(spec) {
        if (!spec) return;
        Quickshell.execDetached(["hyprctl", "keyword", "monitor", String(spec)]);
    }

    function recordActiveToplevel(suppressRecording) {
        if (suppressRecording) return;
        const tl = currentActiveToplevel();
        const addr = addressOfToplevel(tl);
        if (addr.length === 0) return;
        const wsId = workspaceIdOfToplevel(tl) || (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0);
        root.lastActiveWindowAddr = addr;
        root.lastActiveWorkspaceId = wsId;
    }

    Timer {
        id: followUpFocusTimer
        interval: 45
        repeat: false
        onTriggered: {
            const addr = root._followUpFocusAddr;
            const wsId = root._followUpFocusWsId;
            root._followUpFocusAddr = "";
            root._followUpFocusWsId = 0;
            if (!addr) return;
            const curWs = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0;
            if (wsId > 0 && curWs !== wsId) {
                root.dispatchWorkspace(wsId);
            }
            root.dispatchFocusAddress(addr);
        }
    }

    function focusAddress(addr, wsId, scheduleFollowUp) {
        const cleanAddr = normalizeAddr(addr);
        const currentWs = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0;
        const needWsSwitch = wsId > 0 && wsId !== currentWs;
        if (needWsSwitch) {
            root.dispatchWorkspace(wsId);
        }
        if (cleanAddr.length > 0) {
            root.dispatchFocusAddress(cleanAddr);
            if (scheduleFollowUp && (needWsSwitch || wsId > 0)) {
                root._followUpFocusAddr = cleanAddr;
                root._followUpFocusWsId = wsId > 0 ? wsId : 0;
                followUpFocusTimer.restart();
            }
        }
    }

    function focusWindow(tl) {
        if (!tl) return;
        const addr = addressOfToplevel(tl);
        const wsId = workspaceIdOfToplevel(tl);
        if (addr.length > 0 || wsId > 0) {
            root.focusAddress(addr, wsId, true);
        } else if (tl.wayland) {
            tl.wayland.activate();
        }
    }
}
