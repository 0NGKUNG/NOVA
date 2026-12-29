import QtQuick
import Quickshell.Io
import "../config"
import "."

// Extracted IPC handler & action coordinator for Hyprland keybindings and daemon tools.
// Wrapped in a plain QtObject so helper properties/methods are not exposed as IPC slots.
QtObject {
    id: root

    property var islandLoader: null

    property IpcSnapshotBuilder snapshots: IpcSnapshotBuilder {}
    property IpcSystemHandler sysHandler: IpcSystemHandler { snapshots: root.snapshots }
    property IpcCalendarHandler calHandler: IpcCalendarHandler { snapshots: root.snapshots }
    property IpcMonitorHandler monHandler: IpcMonitorHandler { snapshots: root.snapshots }
    property IpcUtilityHandler utilHandler: IpcUtilityHandler { snapshots: root.snapshots }

    function buildNotchSnapshot(rawPage) {
        return root.snapshots.buildNotchSnapshot(rawPage);
    }

    function dispatchAction(payloadJson) {
        let obj = null;
        try {
            obj = JSON.parse(String(payloadJson || "{}"));
        } catch (e) {
            return root.snapshots.err("Invalid JSON payload: " + String(e));
        }
        if (!obj || typeof obj !== "object") return root.snapshots.err("Action payload must be a JSON object.");
        const domain = String(obj.domain || "").trim().toLowerCase();
        const action = String(obj.action || "").trim().toLowerCase();
        if (!domain || !action) return root.snapshots.err("Both 'domain' and 'action' are required.");
        if (domain === "system") return root.sysHandler.dispatchSystem(action, obj);
        if (domain === "focus") return root.sysHandler.dispatchFocus(action, obj);
        if (domain === "calendar") return root.calHandler.dispatchCalendar(action, obj);
        if (domain === "monitor") return root.monHandler.dispatchMonitor(action, obj);
        if (domain === "clip") return root.utilHandler.dispatchClip(action, obj);
        if (domain === "search") return root.utilHandler.dispatchSearch(action, obj);
        if (domain === "agent_chat") return root.utilHandler.dispatchAgentChat(action, obj);
        return root.snapshots.err("Unknown domain '" + domain + "'. Valid: system, focus, calendar, monitor, clip, search, agent_chat.");
    }

    property IpcHandler handler: IpcHandler {
        target: "island"

        function action(payloadJson: string): string {
            return root.dispatchAction(payloadJson);
        }

        function toggle(mode: string): string {
            IslandState.toggleMode(mode);
            return IslandState.open ? "open" : "closed";
        }

        function open(mode: string): string {
            IslandState.openMode(mode);
            return "open";
        }

        function close(): string {
            if (CaptureService.phase === "picking" || CaptureService.phase === "preview") {
                CaptureService.cancel();
            }
            IslandState.closeOverview();
            IslandState.close();
            return "closed";
        }

        function overview(action: string): string {
            const act = String(action || "toggle").trim().toLowerCase();
            if (act === "close") {
                IslandState.closeOverview();
                return "closed";
            }
            if (act === "open") {
                if (CaptureService.phase === "picking" || CaptureService.phase === "preview") CaptureService.cancel();
                IslandState.openOverview();
                return "open";
            }
            if (IslandState.overviewOpen) {
                IslandState.closeOverview();
                return "closed";
            }
            if (CaptureService.phase === "picking" || CaptureService.phase === "preview") CaptureService.cancel();
            IslandState.openOverview();
            return "open";
        }

        function wallpaper(action: string): string {
            const act = String(action || "toggle").trim().toLowerCase();
            if (act === "close") {
                WallpaperService.closePicker();
                return "closed";
            }
            if (act === "open") {
                WallpaperService.openPicker();
                return "open";
            }
            if (act === "next" || act === "prev") {
                const win = root.islandLoader ? root.islandLoader.item : null;
                if (win && typeof win.stepWallpaperStrip === "function") {
                    win.stepWallpaperStrip(act === "next" ? 1 : -1);
                }
                return act;
            }
            WallpaperService.togglePicker();
            return WallpaperService.pickerOpen ? "open" : "closed";
        }

        function lock(): string {
            LockService.lock();
            return "locked";
        }

        function capture(mode: string): string {
            const m = String(mode || "region").trim().toLowerCase();
            if (m === "stop" || m === "cancel") {
                if (CaptureService.phase === "recording") {
                    CaptureService.stopRecording();
                    return "stopping";
                }
                CaptureService.cancel();
                return "idle";
            }
            if (m === "toggle") {
                if (CaptureService.phase === "recording") {
                    CaptureService.stopRecording();
                    return "stopping";
                }
                if (CaptureService.phase === "picking") {
                    CaptureService.cancel();
                    return "idle";
                }
                CaptureService.openPicker("screenshot", "region");
                return "picking";
            }
            if (m === "record") {
                if (CaptureService.phase === "recording") {
                    CaptureService.stopRecording();
                    return "stopping";
                }
                CaptureService.openPicker("record", "region");
                return "picking:record";
            }
            if (m === "window" || m === "screen" || m === "region") {
                CaptureService.openPicker("screenshot", m);
                return "picking:" + m;
            }
            CaptureService.openPicker("screenshot", "region");
            return "picking:region";
        }

        function openSettings(page: string): string {
            IslandState.openSettings(page || "api");
            return "open:" + IslandState.settingsPage;
        }

        function osd(kind: string): string {
            if (kind === "brightness") {
                PowerDisplayService.triggerBrightnessOsd();
            } else {
                IslandState.showTransient(kind, 1400);
            }
            return "ok";
        }

        function topbar(): string {
            Config.enableTopBar = !Config.enableTopBar;
            return Config.enableTopBar ? "shown" : "hidden";
        }

        function focus(): string {
            if (IslandState.open) {
                if (root.islandLoader && root.islandLoader.item) root.islandLoader.item.focusNotch();
                return "focused";
            }
            IslandState.openMode(IslandState.activeTab || "search");
            return "opened";
        }

        function prompt(action: string): string {
            if (action === "accept") {
                if (!IslandState.open && !DesktopService.fullscreenActive && PromptController.hasUrgentPrompt) {
                    return PromptController.handlePromptAction(action);
                }
                return focus();
            }
            return PromptController.handlePromptAction(action);
        }

        function debug_focus(): string {
            const win = root.islandLoader ? root.islandLoader.item : null;
            const af = win ? win.focusedItem : null;
            return JSON.stringify({
                open: IslandState.open,
                activeTab: IslandState.activeTab,
                navZone: IslandState.navZone,
                windowActive: !!(win && win.windowActive),
                focusStage: win ? win._focusStage : "none",
                activeFocusItem: af ? String(af) : "null"
            });
        }

        function debug_island_state(): string {
            const win = root.islandLoader ? root.islandLoader.item : null;
            if (!win || typeof win.debugIslandState !== "function") {
                return JSON.stringify({ error: "island_unmounted" });
            }
            return JSON.stringify(win.debugIslandState());
        }

        function debug_lock_state(): string {
            return JSON.stringify(LockService.debugState());
        }

        function debug_agent_panel(kind: string): string {
            IslandState.openMode("agents");
            IslandState.initialQuery = kind ? ("agent:" + kind) : "";
            return "ok";
        }

        function step(delta: int): string {
            IslandState.stepMainTab(delta);
            return root.buildNotchSnapshot(IslandState.activeTab);
        }

        function state(page: string): string {
            return root.buildNotchSnapshot(page);
        }

        function snapshot(): string {
            return root.buildNotchSnapshot("current");
        }
    }
}
