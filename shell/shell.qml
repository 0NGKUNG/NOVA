//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "./config"
import "./services"
import "./modules/bar"
import "./modules/island"

// NOVA Shell Entry Point: Unbroken TopBar + Independent Morphing Center NOVA Island
ShellRoot {
    id: root

    // TaskMonitor starts lazily when Tasks/System tab opens (0 background CPU/RAM when idle)

    // Guarantee only one `qs -c nova` instance runs (newer launch gracefully retires older ones)
    Process {
        id: singleInstanceGuard
        running: true
        command: [
            "python3", "-c",
            "import os, re, signal, subprocess\n" +
            "me = os.getppid()\n" +
            "def start_time(pid):\n" +
            "    try:\n" +
            "        raw = open(f'/proc/{pid}/stat').read()\n" +
            "        return int(raw.rsplit(')', 1)[1].split()[19])\n" +
            "    except Exception:\n" +
            "        return None\n" +
            "my_st = start_time(me)\n" +
            "if my_st is None: raise SystemExit(0)\n" +
            "out = subprocess.check_output(['qs', 'list', '-c', 'nova'], text=True, stderr=subprocess.DEVNULL)\n" +
            "for m in re.finditer(r'Process ID:\\s*(\\d+)', out):\n" +
            "    pid = int(m.group(1))\n" +
            "    if pid == me: continue\n" +
            "    st = start_time(pid)\n" +
            "    if st is None: continue\n" +
            "    if st < my_st or (st == my_st and pid < me):\n" +
            "        try: os.kill(pid, signal.SIGTERM)\n" +
            "        except OSError: pass\n"
        ]
    }

    // 1. Optional continuous floating bar (disabled by default in Island-Only Mode; hidden on fullscreen monitors)
    Variants {
        model: {
            if (!Config.enableTopBar) return [];
            const out = [];
            const screens = Quickshell.screens;
            for (let i = 0; i < screens.length; i++) {
                const sc = screens[i];
                const mon = Hyprland.monitorFor(sc);
                const fs = !!(mon && mon.activeWorkspace && mon.activeWorkspace.hasFullscreen);
                if (!fs) out.push(sc);
            }
            return out;
        }

        TopBar {
            required property var modelData
            screen: modelData
        }
    }

    readonly property bool islandWanted: Config.enableBuiltinIsland && (!SystemState.fullscreenActive || IslandState.open)
    property bool islandMounted: true

    Component.onCompleted: {
        root.islandMounted = root.islandWanted;
    }

    onIslandWantedChanged: {
        if (root.islandWanted) {
            fullscreenUnloadTimer.stop();
            fullscreenGcTimer.stop();
            root.islandMounted = true;
        } else {
            fullscreenUnloadTimer.restart();
        }
    }

    Timer {
        id: fullscreenUnloadTimer
        interval: 330
        repeat: false
        onTriggered: {
            if (!root.islandWanted) {
                root.islandMounted = false;
                fullscreenGcTimer.restart();
            }
        }
    }

    Timer {
        id: fullscreenGcTimer
        interval: 200
        repeat: false
        onTriggered: gc()
    }

    // 2. Special Overlay NOVA Island (flows up into top bezel on fullscreen, then unloads completely to free GPU/VRAM & allow Hyprland direct scanout)
    LazyLoader {
        id: islandLoader
        active: root.islandMounted

        NovaIslandWindow {
            visible: true
            hiddenForFullscreen: !root.islandWanted
            screen: {
                const fm = Hyprland.focusedMonitor;
                const list = Quickshell.screens;
                if (fm) {
                    for (let i = 0; i < list.length; i++) {
                        if (list[i].name === fm.name) return list[i];
                    }
                }
                return list.length > 0 ? list[0] : null;
            }
        }
    }

    // IPC entry point for Hyprland keybindings (Super + R / Super + Tab)
    IpcHandler {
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
                SystemState.triggerBrightnessOsd();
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
                if (islandLoader.item) islandLoader.item.focusNotch();
                return "focused";
            }
            IslandState.openMode(IslandState.activeTab || "agents");
            return "opened";
        }

        function prompt(action: string): string {
            if (action === "accept") {
                if (!IslandState.open && !SystemState.fullscreenActive && (NovaDaemon.urgentApproval !== null || NovaDaemon.urgentQuestion !== null)) {
                    return SearchService.handlePromptAction(action);
                }
                return focus();
            }
            return SearchService.handlePromptAction(action);
        }

        function debug_focus(): string {
            const win = islandLoader.item;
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
            IslandState.initialQuery = "";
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
    }

    function clipText(val, maxLen) {
        const s = String(val === undefined || val === null ? "" : val).replace(/\s+/g, " ").trim();
        return s.length > maxLen ? (s.slice(0, maxLen) + "…") : s;
    }

    function buildCalendarSummary(limit) {
        const items = NovaDaemon.calendarItems || [];
        const today = NovaDaemon.todayDateString();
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
                hasUrgentPrompt: !!SearchService.hasUrgentPrompt
            };
        }
        if (page === "agents") {
            const list = NovaDaemon.sessions || [];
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
            const apprs = (NovaDaemon.pendingApprovals || []).slice(0, 5).map(a => ({
                tool: String((a && a.toolName) || "Tool"),
                workspace: String((a && a.workspaceName) || "")
            }));
            const qs = (NovaDaemon.pendingQuestions || []).slice(0, 5).map(q => {
                const q0 = (q && Array.isArray(q.questions) && q.questions.length > 0) ? q.questions[0] : null;
                return {
                    workspace: String((q && q.workspaceName) || ""),
                    question: root.clipText(q0 ? (q0.question || "") : "", 160)
                };
            });
            return {
                activeSessionCount: NovaDaemon.activeSessionCount,
                sessions: sessions,
                pendingApprovals: apprs,
                pendingQuestions: qs
            };
        }
        if (page === "chat") {
            const th = NovaDaemon.activeThread;
            const msgs = (th && Array.isArray(th.messages)) ? th.messages : [];
            const tail = msgs.slice(Math.max(0, msgs.length - 6)).map(m => ({
                role: String((m && m.role) || ""),
                content: root.clipText((m && m.content) || "", 240)
            }));
            return {
                provider: String(NovaDaemon.chatProvider || ""),
                streaming: !!NovaDaemon.chatStreaming,
                voiceState: String(NovaDaemon.voiceState || "idle"),
                voiceLiveModel: String(NovaDaemon.voiceLiveModelName || ""),
                threadCount: (NovaDaemon.chatThreads || []).length,
                activeThreadTitle: root.clipText(th ? th.title : "", 80),
                activeThreadModel: th && th.model ? String(th.model) : null,
                recentMessages: tail
            };
        }
        if (page === "system" || page === "notifs" || page === "power" || page === "calendar") {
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
                time: String(SystemState.timeText || ""),
                date: String(SystemState.dateText || ""),
                keyboardLayout: String(SystemState.keyboardLayout || ""),
                batteryPercent: SystemState.batteryPercent,
                batteryCharging: !!SystemState.batteryCharging,
                powerSaverActive: !!SystemState.powerSaverActive,
                volumePercent: SystemState.volumePercent,
                audioMuted: !!SystemState.audioMuted,
                micMuted: !!SystemState.micMuted,
                brightnessPercent: SystemState.brightnessPercent,
                wifiEnabled: !!SystemState.wifiEnabled,
                wifiSsid: String(SystemState.wifiSsid || ""),
                btEnabled: !!SystemState.btEnabled,
                btConnectedName: String(SystemState.btConnectedName || ""),
                nightLightEnabled: !!SystemState.nightLightEnabled,
                stayAwakeEnabled: !!SystemState.stayAwakeEnabled,
                displayCastMode: String(SystemState.displayCastMode || ""),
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
                mode: String(NovaDaemon.focusMode || "focus"),
                running: !!NovaDaemon.focusRunning,
                remainingText: String(NovaDaemon.focusTimeText || ""),
                remainingSec: NovaDaemon.focusRemainingSec,
                totalSec: NovaDaemon.focusTotalSec,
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
            availablePages: ["search", "windows", "agents", "chat", "system", "notifs", "power", "calendar", "apps", "focus", "clip"]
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
}
