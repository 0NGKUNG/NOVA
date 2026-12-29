pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import "."

// Centralized, input-validated Hyprland Lua/classic dispatcher and window tracker.
Singleton {
    id: root

    property string lastActiveWindowAddr: ""
    property int lastActiveWorkspaceId: 0
    readonly property string wallpaperPath: WallpaperService.effectiveSolidBlack ? "" : WallpaperService.wallpaperPath
    property string _followUpFocusAddr: ""
    property int _followUpFocusWsId: 0

    function refreshWallpaper(_monitorName, _force) {
        WallpaperService.refresh();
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
            DaemonClient.apiRequest("POST", "/api/system/hypr/dispatch", {
                mode: "move_window",
                address: cleanAddr,
                workspaceId: id,
                silent: !!silent,
                preserveCursor: true
            }, null, null);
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
            DaemonClient.apiRequest("POST", "/api/system/hypr/dispatch", {
                mode: "close_window",
                address: cleanAddr,
                preserveCursor: true
            }, null, null);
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
        DaemonClient.apiRequest("POST", "/api/system/hypr/dispatch", {
            mode: "eval",
            lua: String(lua)
        }, null, null);
    }

    function dispatchMonitorConf(spec) {
        if (!spec) return;
        DaemonClient.apiRequest("POST", "/api/system/hypr/dispatch", {
            mode: "keyword",
            key: "monitor",
            value: String(spec)
        }, null, null);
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
