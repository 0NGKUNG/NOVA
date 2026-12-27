import QtQuick
import Quickshell
import Quickshell.Io
import "../config"
import "."

// Extracted IPC handler & state snapshot serializer for Hyprland keybindings.
// Wrapped in a plain QtObject so helper methods and properties are not exposed as IPC slots.
QtObject {
    id: root

    property var islandLoader: null

    function clipText(val, maxLen) {
        const s = String(val === undefined || val === null ? "" : val).replace(/\s+/g, " ").trim();
        return s.length > maxLen ? (s.slice(0, maxLen) + "…") : s;
    }

    function buildCalendarSummary(limit) {
        const items = CalendarService.calendarItems || [];
        const today = CalendarService.todayDateString();
        const out = [];
        for (let i = 0; i < items.length && out.length < limit; i++) {
            const it = items[i];
            if (!it) continue;
            const doneMap = it.doneDates || {};
            out.push({
                id: String(it.id || ""),
                title: root.clipText(it.title || "", 100),
                date: it.date ? String(it.date) : null,
                start: String(it.start || ""),
                end: String(it.end || ""),
                tag: String(it.tag || ""),
                doneToday: !!doneMap[today]
            });
        }
        return { total: items.length, today: today, items: out };
    }

    function buildNotchPageContent(page) {
        if (page === "search" || page === "windows") {
            const cmds = SearchService.commands || [];
            const cmdTitles = [];
            for (let i = 0; i < cmds.length && cmdTitles.length < 12; i++) {
                if (cmds[i] && cmds[i].title) cmdTitles.push(String(cmds[i].title));
            }
            return {
                query: String(IslandState.initialQuery || ""),
                commandCount: cmds.length,
                commands: cmdTitles,
                hasUrgentPrompt: !!PromptController.hasUrgentPrompt
            };
        }
        if (page === "agents") {
            const list = MissionControlService.sessions || [];
            const sessions = [];
            for (let i = 0; i < list.length && sessions.length < 8; i++) {
                const s = list[i];
                if (!s || !s.createdByNova) continue;
                sessions.push({
                    id: String(s.conversationId || ""),
                    title: root.clipText(s.title || s.prompt || s.name || "", 100),
                    workspace: String(s.workspacePath || ""),
                    status: String(s.status || ""),
                    bgRunning: !!s.bgRunning
                });
            }
            const apprs = (MissionControlService.pendingApprovals || []).slice(0, 5).map(a => ({
                tool: String((a && a.toolName) || "Tool"),
                workspace: String((a && a.workspaceName) || "")
            }));
            const qs = (MissionControlService.pendingQuestions || []).slice(0, 5).map(q => {
                const q0 = (q && Array.isArray(q.questions) && q.questions.length > 0) ? q.questions[0] : null;
                return {
                    workspace: String((q && q.workspaceName) || ""),
                    question: root.clipText(q0 ? (q0.question || "") : "", 160)
                };
            });
            return {
                activeSessionCount: MissionControlService.activeSessionCount,
                sessions: sessions,
                pendingApprovals: apprs,
                pendingQuestions: qs
            };
        }
        if (page === "chat") {
            const th = ChatService.activeThread;
            const msgs = (th && Array.isArray(th.messages)) ? th.messages : [];
            const tail = msgs.slice(Math.max(0, msgs.length - 6)).map(m => ({
                role: String((m && m.role) || ""),
                content: root.clipText((m && m.content) || "", 240)
            }));
            return {
                provider: String(ChatService.chatProvider || ""),
                streaming: !!ChatService.chatStreaming,
                voiceState: String(VoiceService.voiceState || "idle"),
                voiceLiveModel: String(VoiceService.voiceLiveModelName || ""),
                threadCount: (ChatService.chatThreads || []).length,
                activeThreadTitle: root.clipText(th ? th.title : "", 80),
                activeThreadModel: th && th.model ? String(th.model) : null,
                recentMessages: tail
            };
        }
        if (page === "system" || page === "notifs" || page === "power") {
            const nlist = NotifService.notifications || [];
            const notifs = [];
            for (let i = 0; i < nlist.length && notifs.length < 8; i++) {
                const n = nlist[i];
                if (!n) continue;
                notifs.push({
                    app: root.clipText(n.appName || "", 40),
                    summary: root.clipText(n.summary || "", 120),
                    body: root.clipText(n.body || "", 180)
                });
            }
            const pl = MediaViz.activePlayer;
            return {
                time: String(DesktopService.timeText || ""),
                date: String(DesktopService.dateText || ""),
                keyboardLayout: String(DesktopService.keyboardLayout || ""),
                batteryPercent: PowerDisplayService.batteryPercent,
                batteryCharging: !!PowerDisplayService.batteryCharging,
                powerSaverActive: !!PowerDisplayService.powerSaverActive,
                volumePercent: AudioService.volumePercent,
                audioMuted: !!AudioService.audioMuted,
                micMuted: !!AudioService.micMuted,
                brightnessPercent: PowerDisplayService.brightnessPercent,
                wifiEnabled: !!NetworkService.wifiEnabled,
                wifiSsid: String(NetworkService.wifiSsid || ""),
                btEnabled: !!BluetoothService.btEnabled,
                btConnectedName: String(BluetoothService.btConnectedName || ""),
                nightLightEnabled: !!PowerDisplayService.nightLightEnabled,
                stayAwakeEnabled: !!PowerDisplayService.stayAwakeEnabled,
                displayCastMode: String(PowerDisplayService.displayCastMode || ""),
                dnd: !!NotifService.dnd,
                notifCount: NotifService.count,
                notifications: notifs,
                media: pl ? {
                    playing: !!pl.isPlaying,
                    app: String(pl.identity || ""),
                    title: root.clipText(pl.trackTitle || "", 100),
                    artist: root.clipText(pl.trackArtist || "", 80)
                } : null,
                calendar: root.buildCalendarSummary(10)
            };
        }
        if (page === "apps" || page === "tasks") {
            const plist = TaskMonitor.processes || [];
            const byCpu = plist.slice().sort((a, b) => Number((b && b.cpu) || 0) - Number((a && a.cpu) || 0));
            const topProcs = [];
            for (let i = 0; i < byCpu.length && topProcs.length < 8; i++) {
                const p = byCpu[i];
                if (!p) continue;
                topProcs.push({
                    pid: p.pid,
                    name: String(p.comm || ""),
                    cpuPct: Number(p.cpu || 0),
                    ramMb: Math.round(Number(p.rssKb || 0) / 1024),
                    gpuPct: Number(p.gpu || 0)
                });
            }
            return {
                telemetryActive: plist.length > 0,
                cpuPct: Math.round(Number(TaskMonitor.cpuPct || 0) * 10) / 10,
                ramUsedGb: Math.round(Number(TaskMonitor.ramUsedGb || 0) * 100) / 100,
                ramTotalGb: Math.round(Number(TaskMonitor.ramTotalGb || 0) * 100) / 100,
                ramPct: Math.round(Number(TaskMonitor.ramPct || 0) * 10) / 10,
                gpuPct: Math.round(Number(TaskMonitor.gpuPct || 0) * 10) / 10,
                tempC: TaskMonitor.tempC,
                batWatts: Math.round(Number(TaskMonitor.batWatts || 0) * 10) / 10,
                procsTotal: TaskMonitor.procsTotal,
                topProcesses: topProcs
            };
        }
        if (page === "focus") {
            return {
                mode: String(FocusService.focusMode || "focus"),
                running: !!FocusService.focusRunning,
                remainingText: String(FocusService.focusTimeText || ""),
                remainingSec: FocusService.focusRemainingSec,
                totalSec: FocusService.focusTotalSec,
                tasks: root.buildCalendarSummary(12)
            };
        }
        if (page === "clip" || page === "shelf") {
            const clist = ClipboardService.items || [];
            const items = [];
            for (let i = 0; i < clist.length && items.length < 10; i++) {
                const it = clist[i];
                if (!it) continue;
                items.push({
                    id: String(it.id || ""),
                    isImage: !!it.isImage,
                    pinned: !!it.pinned,
                    preview: root.clipText(it.preview || "", 160)
                });
            }
            return { count: clist.length, items: items };
        }
        return {};
    }

    function buildNotchSnapshot(rawPage) {
        const req = String(rawPage || "").trim().toLowerCase();
        const page = (req === "" || req === "current") ? String(IslandState.activeTab || "search") : req;
        const base = {
            open: !!IslandState.open,
            activeTab: String(IslandState.activeTab || "search"),
            systemSubTab: String(IslandState.systemSubTab || "controls"),
            availablePages: ["search", "windows", "agents", "chat", "system", "notifs", "power", "apps", "focus", "clip"]
        };
        if (page === "all") {
            base.requestedPage = "all";
            base.pages = {
                search: root.buildNotchPageContent("search"),
                agents: root.buildNotchPageContent("agents"),
                chat: root.buildNotchPageContent("chat"),
                system: root.buildNotchPageContent("system"),
                apps: root.buildNotchPageContent("apps"),
                focus: root.buildNotchPageContent("focus"),
                clip: root.buildNotchPageContent("clip")
            };
            return JSON.stringify(base);
        }
        base.requestedPage = page;
        base.content = root.buildNotchPageContent(page);
        return JSON.stringify(base);
    }

    property IpcHandler handler: IpcHandler {
        target: "island"

        function toggle(mode: string): string {
            IslandState.toggleMode(mode);
            return IslandState.open ? "open" : "closed";
        }

        function open(mode: string): string {
            IslandState.openMode(mode);
            return "open";
        }

        function close(): string {
            IslandState.close();
            return "closed";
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
