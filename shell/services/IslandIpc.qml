import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "../config"
import "../utils/CalendarLogic.js" as CalLogic
import "../modules/island/tasks/MonitorHistory.js" as MonHist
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

    function buildCalendarDaySnapshot(rawDate) {
        const today = CalendarService.todayDateString();
        const cand = String(rawDate || "").trim();
        const dk = /^\d{4}-\d{2}-\d{2}$/.test(cand)
            ? cand
            : (String(IslandState.calendarSelectedDate || "").trim() || today);
        const occ = CalLogic.occurrencesForDate(CalendarService.calendarItems, dk, today);
        const sched = [];
        const rawSched = (occ && occ.schedule) ? occ.schedule : [];
        for (let i = 0; i < rawSched.length; i++) {
            const entry = rawSched[i];
            if (!entry || !entry.item) continue;
            sched.push({
                id: String(entry.item.id || ""),
                title: root.clipText(entry.item.title || "", 100),
                start: String(entry.start || ""),
                end: String(entry.end || ""),
                tag: String(entry.item.tag || ""),
                note: root.clipText(entry.item.note || "", 60),
                isRepeating: !!entry.isRep,
                done: !!entry.done
            });
        }
        const todos = [];
        const rawTodos = (occ && occ.todos) ? occ.todos : [];
        for (let i = 0; i < rawTodos.length; i++) {
            const entry = rawTodos[i];
            if (!entry || !entry.item) continue;
            todos.push({
                id: String(entry.item.id || ""),
                title: root.clipText(entry.item.title || "", 100),
                tag: String(entry.item.tag || ""),
                done: !!entry.done
            });
        }
        const rawSpecs = CalLogic.specialsForDate(CalendarService.calendarItems, dk, String(Theme.mauve));
        const specs = [];
        for (let i = 0; i < rawSpecs.length; i++) {
            const sp = rawSpecs[i];
            if (!sp) continue;
            specs.push({
                title: root.clipText(sp.title || "", 100),
                emote: String(sp.emote || ""),
                yearsLabel: String(sp.yearsLabel || "")
            });
        }
        const hol = HolidayService.getHoliday(dk);
        const dt = CalLogic.parseDateKey(dk);
        return {
            date: dk,
            weekday: CalLogic.SHORT_DAYS[dt.getDay()],
            today: today,
            scheduleCount: sched.length,
            schedule: sched,
            todos: todos,
            specials: specs,
            holiday: hol ? { name: String(hol.name || ""), isPublic: !!hol.isPublic } : null
        };
    }

    function buildCalendarMonthSnapshot(rawMonth) {
        const today = CalendarService.todayDateString();
        const fallback = (String(IslandState.calendarSelectedDate || "").trim() || today).slice(0, 7);
        const ym = /^\d{4}-\d{2}$/.test(String(rawMonth || "").trim()) ? String(rawMonth).trim() : fallback;
        const mm = ym.slice(5, 7);
        const reps = CalLogic.activeRepeats(CalendarService.calendarItems, today);
        const activeRepeats = [];
        for (let i = 0; i < reps.length; i++) {
            const it = reps[i];
            if (!it) continue;
            const slots = CalLogic.toList(it.slots);
            for (let s = 0; s < slots.length; s++) {
                const sl = slots[s];
                if (!sl) continue;
                const meta = CalLogic.slotMeta(it, sl);
                activeRepeats.push({
                    id: String(it.id || ""),
                    title: root.clipText(it.title || "", 100),
                    tag: String(it.tag || ""),
                    days: CalLogic.toList(sl.days),
                    start: String(sl.start || ""),
                    end: String(sl.end || ""),
                    from: meta.from || "",
                    until: meta.until || ""
                });
            }
        }
        const items = CalendarService.calendarItems || [];
        const monthEvents = [];
        const monthSpecials = [];
        for (let i = 0; i < items.length; i++) {
            const it = items[i];
            if (!it) continue;
            const d = String(it.date || "");
            if (it.tag === "special") {
                if (d.slice(5, 7) === mm) {
                    const parsed = CalLogic.parseSpecialTitle(it.title);
                    monthSpecials.push({
                        id: String(it.id || ""),
                        date: ym + "-" + d.slice(8, 10),
                        title: root.clipText(parsed.title || "", 100),
                        emote: String(parsed.emote || "")
                    });
                }
            } else if (d.indexOf(ym) === 0 && CalLogic.toList(it.slots).length === 0) {
                monthEvents.push({
                    id: String(it.id || ""),
                    date: d,
                    title: root.clipText(it.title || "", 100),
                    start: String(it.start || ""),
                    end: String(it.end || ""),
                    tag: String(it.tag || "")
                });
            }
        }
        const year = Number(ym.slice(0, 4));
        const monthNum = Number(ym.slice(5, 7));
        const daysInMonth = new Date(year, monthNum, 0).getDate();
        const monthHolidays = [];
        for (let dNum = 1; dNum <= daysInMonth; dNum++) {
            const dd = (dNum < 10 ? "0" : "") + dNum;
            const dateStr = ym + "-" + dd;
            const hol = HolidayService.getHoliday(dateStr);
            if (hol) {
                monthHolidays.push({
                    date: dateStr,
                    name: String(hol.name || ""),
                    isPublic: !!hol.isPublic
                });
            }
        }
        return {
            month: ym,
            activeRepeats: activeRepeats,
            monthEvents: monthEvents,
            monthSpecials: monthSpecials,
            monthHolidays: monthHolidays
        };
    }

    function buildCalendarSummary(limit) {
        const snap = root.buildCalendarDaySnapshot(IslandState.calendarSelectedDate || CalendarService.todayDateString());
        snap.totalSavedItems = (CalendarService.calendarItems || []).length;
        return snap;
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
                let lastReply = String(s.latestOutput || "").trim();
                if (!lastReply && Array.isArray(s.turns) && s.turns.length > 0) {
                    const lastTurn = s.turns[s.turns.length - 1];
                    if (lastTurn && lastTurn.assistantOutput) {
                        lastReply = String(lastTurn.assistantOutput || "").trim();
                    }
                }
                sessions.push({
                    id: String(s.conversationId || ""),
                    title: root.clipText(s.title || s.prompt || s.name || "", 100),
                    workspace: String(s.workspacePath || ""),
                    status: String(s.status || ""),
                    phase: String(s.phase || ""),
                    model: String(s.runtimeModel || s.modelName || ""),
                    lastError: s.lastError ? root.clipText(s.lastError, 160) : "",
                    lastReply: lastReply ? root.clipText(lastReply, 600) : "",
                    bgRunning: !!s.bgRunning
                });
            }
            const rawModels = AgentService.agyModels || [];
            const availModels = [];
            for (let i = 0; i < rawModels.length && availModels.length < 12; i++) {
                const m = rawModels[i];
                if (!m || !m.id) continue;
                availModels.push({
                    id: String(m.id || ""),
                    label: String(m.label || m.name || m.id || "")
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
                selectedModelId: String(AgentService.selectedModelId || ""),
                availableModels: availModels,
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
                calendarViewMode: String(IslandState.calendarViewMode || "today"),
                calendarSelectedDate: String(IslandState.calendarSelectedDate || ""),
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

    function _ok(domain, action, summary, state) {
        return JSON.stringify({
            ok: true,
            domain: domain,
            action: action,
            summary: summary || "Done",
            state: state || ({})
        });
    }

    function _err(msg, extra) {
        const out = { ok: false, error: String(msg || "Action failed") };
        if (extra && typeof extra === "object") {
            const keys = Object.keys(extra);
            for (let i = 0; i < keys.length; i++) out[keys[i]] = extra[keys[i]];
        }
        return JSON.stringify(out);
    }

    function _wantBool(args) {
        return (args && typeof args.enabled === "boolean") ? args.enabled : null;
    }

    function _isProtectedProc(name) {
        const n = String(name || "").trim().toLowerCase();
        const blocked = [
            "systemd", "hyprland", "qs", "quickshell", "nova-daemon",
            "dbus-broker", "dbus-broker-lau", "pipewire", "wireplumber",
            "xwayland", "login", "sddm", "agetty", "kwin", "init"
        ];
        return blocked.indexOf(n) !== -1;
    }

    function _findClipItem(args) {
        const list = ClipboardService.items || [];
        if (args.id !== undefined && args.id !== null && String(args.id).length > 0) {
            const idStr = String(args.id);
            for (let i = 0; i < list.length; i++) {
                if (list[i] && String(list[i].id) === idStr) return list[i];
            }
            return null;
        }
        if (args.index !== undefined && args.index !== null && !isNaN(Number(args.index))) {
            const idx = Math.floor(Number(args.index));
            return (idx >= 0 && idx < list.length) ? list[idx] : null;
        }
        const q = String(args.query || "").trim().toLowerCase();
        if (q.length > 0) {
            for (let i = 0; i < list.length; i++) {
                const it = list[i];
                if (it && !it.isImage && String(it.preview || "").toLowerCase().indexOf(q) !== -1) {
                    return it;
                }
            }
        }
        return null;
    }

    function _findCalendarItem(args) {
        const list = CalendarService.calendarItems || [];
        if (args.id && String(args.id).length > 0) {
            const idStr = String(args.id);
            for (let i = 0; i < list.length; i++) {
                if (list[i] && String(list[i].id) === idStr) return { item: list[i] };
            }
            return { error: "No calendar item with id '" + idStr + "'." };
        }
        const titleQ = String(args.title || "").trim().toLowerCase();
        if (!titleQ) return { error: "Provide id or title." };
        const matches = [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            if (it && String(it.title || "").toLowerCase().indexOf(titleQ) !== -1) {
                matches.push(it);
            }
        }
        if (matches.length === 0) return { error: "No calendar item matching '" + args.title + "'." };
        if (matches.length > 1) return { error: "Multiple calendar items match '" + args.title + "'. Pass id or a more specific title." };
        return { item: matches[0] };
    }

    function _dispatchSystem(action, args) {
        if (action === "brightness") {
            let target = PowerDisplayService.brightnessPercent;
            if (args.value !== undefined && args.value !== null && !isNaN(Number(args.value))) {
                target = Number(args.value);
            } else if (args.delta !== undefined && args.delta !== null && !isNaN(Number(args.delta))) {
                target = PowerDisplayService.brightnessPercent + Number(args.delta);
            } else {
                return root._err("Provide value (5-100) or delta.");
            }
            target = Math.max(5, Math.min(100, Math.round(target)));
            PowerDisplayService.setBrightnessPercent(target);
            return root._ok("system", action, "Brightness " + target + "%", { brightnessPercent: target });
        }
        if (action === "volume") {
            if (args.value !== undefined && args.value !== null && !isNaN(Number(args.value))) {
                const v = Math.max(0, Math.min(150, Math.round(Number(args.value))));
                AudioService.setVolumePercent(v);
                return root._ok("system", action, "Volume " + v + "%", { volumePercent: v });
            }
            if (args.delta !== undefined && args.delta !== null && !isNaN(Number(args.delta))) {
                const d = Math.round(Number(args.delta));
                AudioService.adjustVolume(d);
                return root._ok("system", action, "Volume adjusted " + (d >= 0 ? "+" : "") + d + "%", { volumePercent: AudioService.volumePercent });
            }
            return root._err("Provide value (0-100) or delta.");
        }
        if (action === "mute") {
            const want = root._wantBool(args);
            if (want === null || want !== !!AudioService.audioMuted) AudioService.toggleMute();
            const next = want === null ? !AudioService.audioMuted : want;
            return root._ok("system", action, next ? "Audio muted" : "Audio unmuted", { audioMuted: next });
        }
        if (action === "mic_mute") {
            const want = root._wantBool(args);
            if (want === null || want !== !!AudioService.micMuted) AudioService.toggleMicMute();
            const next = want === null ? !AudioService.micMuted : want;
            return root._ok("system", action, next ? "Mic muted" : "Mic unmuted", { micMuted: next });
        }
        if (action === "audio_sink") {
            const q = String(args.name || "").trim().toLowerCase();
            const sinks = AudioService.audioSinks || [];
            if (!q) {
                return root._ok("system", action, "Available audio sinks", {
                    sinks: sinks.map(s => ({ name: s.name, label: s.label || s.description || s.name }))
                });
            }
            for (let i = 0; i < sinks.length; i++) {
                const s = sinks[i];
                if (!s) continue;
                const hay = (String(s.name || "") + " " + String(s.description || "") + " " + String(s.label || "")).toLowerCase();
                if (hay.indexOf(q) !== -1) {
                    AudioService.setDefaultAudioSink(s.name);
                    return root._ok("system", action, "Switched audio to " + (s.label || s.description || s.name), { sink: s.name });
                }
            }
            return root._err("No audio sink matching '" + args.name + "'.");
        }
        if (action === "wifi") {
            const want = root._wantBool(args);
            const cur = !!NetworkService.wifiEnabled;
            if (want === null || want !== cur) NetworkService.toggleWifi();
            const next = want === null ? !cur : want;
            return root._ok("system", action, next ? "Wi-Fi on" : "Wi-Fi off", { wifiEnabled: next });
        }
        if (action === "bluetooth") {
            const want = root._wantBool(args);
            const cur = !!BluetoothService.btEnabled;
            if (want === null || want !== cur) BluetoothService.toggleBluetooth();
            const next = want === null ? !cur : want;
            return root._ok("system", action, next ? "Bluetooth on" : "Bluetooth off", { btEnabled: next });
        }
        if (action === "bluetooth_connect" || action === "bluetooth_disconnect") {
            const isConnect = action === "bluetooth_connect";
            if (isConnect && !BluetoothService.btEnabled) {
                return root._err("Bluetooth adapter is off. Turn Bluetooth on first.");
            }
            const q = String(args.name || "").trim().toLowerCase();
            if (!q) return root._err("Provide device name or MAC substring (e.g. 'Headphones', 'Controller').");
            const devs = BluetoothService.btDevices || [];
            let matched = null;
            const known = [];
            for (let i = 0; i < devs.length; i++) {
                const d = devs[i];
                if (!d) continue;
                const dName = String(d.name || d.deviceName || "").trim();
                const dAddr = String(d.address || "").trim();
                if (dName) known.push(dName);
                const hay = (dName + " " + dAddr).toLowerCase();
                if (!matched && hay.indexOf(q) !== -1) matched = d;
            }
            if (!matched) {
                return root._err(
                    "No Bluetooth device matching '" + args.name + "'."
                    + (known.length > 0 ? (" Available: " + known.slice(0, 8).join(", ")) : "")
                );
            }
            const devName = String(matched.name || matched.deviceName || matched.address || args.name);
            if (isConnect) BluetoothService.btConnect(matched);
            else BluetoothService.btDisconnect(matched);
            return root._ok(
                "system",
                action,
                (isConnect ? "Connecting to " : "Disconnecting ") + devName,
                { name: devName, address: String(matched.address || ""), connected: !!matched.connected }
            );
        }
        if (action === "night_light") {
            if (args.deltaK !== undefined && args.deltaK !== null && !isNaN(Number(args.deltaK))) {
                PowerDisplayService.adjustNightLightTemp(Math.round(Number(args.deltaK)));
                return root._ok("system", action, "Night Light temp adjusted", { nightLightTemp: PowerDisplayService.nightLightTemp });
            }
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.nightLightEnabled;
            if (want === null) PowerDisplayService.toggleNightLight();
            else PowerDisplayService.setNightLight(want);
            const next = want === null ? !cur : want;
            return root._ok("system", action, next ? "Night Light on" : "Night Light off", { nightLightEnabled: next });
        }
        if (action === "stay_awake") {
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.stayAwakeEnabled;
            if (want === null) PowerDisplayService.toggleStayAwake();
            else PowerDisplayService.setStayAwake(want);
            const next = want === null ? !cur : want;
            return root._ok("system", action, next ? "Stay Awake on" : "Stay Awake off", { stayAwakeEnabled: next });
        }
        if (action === "power_saver") {
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.powerSaverActive;
            if (want === null || want !== cur) PowerDisplayService.togglePowerSaver();
            const next = want === null ? !cur : want;
            return root._ok("system", action, next ? "Power Saver on" : "Power Saver off", { powerSaverActive: next });
        }
        if (action === "charge_limit") {
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.chargeLimitEnabled;
            if (want === null) PowerDisplayService.toggleChargeLimit();
            else PowerDisplayService.setChargeLimit(want);
            const next = want === null ? !cur : want;
            return root._ok("system", action, next ? "Charge Limit on" : "Charge Limit off", { chargeLimitEnabled: next });
        }
        if (action === "auto_rotate") {
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.autoRotateEnabled;
            if (want === null || want !== cur) PowerDisplayService.toggleAutoRotate();
            const next = want === null ? !cur : want;
            return root._ok("system", action, next ? "Auto-rotate on" : "Auto-rotate off", { autoRotateEnabled: next });
        }
        if (action === "dnd") {
            const want = root._wantBool(args);
            const cur = !!NotifService.dnd;
            if (want === null || want !== cur) NotifService.toggleDnd();
            const next = want === null ? !cur : want;
            return root._ok("system", action, next ? "DND on" : "DND off", { dnd: next });
        }
        if (action === "clear_notifs") {
            const count = NotifService.count;
            NotifService.clearAll();
            return root._ok("system", action, "Cleared " + count + " notifications", { notifCount: 0 });
        }
        if (action === "display_mode") {
            const m = String(args.mode || "").trim().toLowerCase();
            if (["extend", "mirror", "external", "laptop"].indexOf(m) === -1) {
                return root._err("Invalid display_mode. Use: extend, mirror, external, laptop.");
            }
            PowerDisplayService.setDisplayCastMode(m);
            return root._ok("system", action, "Display mode: " + m, { displayCastMode: m });
        }
        if (action === "topbar") {
            const want = root._wantBool(args);
            Config.enableTopBar = (want === null) ? !Config.enableTopBar : want;
            return root._ok("system", action, Config.enableTopBar ? "Top bar shown" : "Top bar hidden", { enableTopBar: !!Config.enableTopBar });
        }
        if (action === "keyboard_layout") {
            DesktopService.switchKeyboardLayout();
            return root._ok("system", action, "Switched keyboard layout", { keyboardLayout: String(DesktopService.keyboardLayout || "") });
        }
        if (action === "open_settings") {
            const pg = String(args.page || "api").trim().toLowerCase();
            const sub = String(args.sub_page || "").trim().toLowerCase();
            IslandState.openSettings(pg, sub);
            return root._ok(
                "system",
                action,
                "Opened NOVA Settings (" + pg + (sub ? ("/" + sub) : "") + ")",
                { page: pg, subPage: sub }
            );
        }
        if (action === "open_panel") {
            const p = String(args.panel || "").trim().toLowerCase();
            if (["wifi", "bluetooth", "sound", "display", "notifs", "close"].indexOf(p) === -1) {
                return root._err("Invalid panel. Use: wifi, bluetooth, sound, display, notifs, close.");
            }
            IslandState.systemPanelTarget = (p === "notifs" || p === "close") ? "" : p;
            IslandState.systemPanelCommandSerial += 1;
            if (!IslandState.open || IslandState.activeTab !== "system") {
                IslandState.openMode("system");
            }
            const extra = { panel: p };
            if (p === "wifi") {
                if (NetworkService.wifiEnabled && typeof NetworkService.requestWifiRescan === "function") {
                    NetworkService.requestWifiRescan();
                }
                const nets = NetworkService.wifiNetworks || [];
                const wifiList = [];
                for (let i = 0; i < nets.length && wifiList.length < 15; i++) {
                    const n = nets[i];
                    if (!n) continue;
                    wifiList.push({
                        ssid: String(n.name || ""),
                        signalPct: NetworkService.wifiSignalPercent(n),
                        connected: !!n.connected,
                        secured: NetworkService.wifiIsSecured(n),
                        security: NetworkService.wifiSecurityLabel(n)
                    });
                }
                extra.wifiEnabled = !!NetworkService.wifiEnabled;
                extra.connectedSsid = String(NetworkService.wifiSsid || "");
                extra.wifiNetworks = wifiList;
                return root._ok(
                    "system",
                    action,
                    "Opened wifi panel (" + wifiList.length + " network(s))",
                    extra
                );
            }
            if (p === "bluetooth") {
                const devs = BluetoothService.btDevices || [];
                const btList = [];
                for (let i = 0; i < devs.length && btList.length < 15; i++) {
                    const d = devs[i];
                    if (!d) continue;
                    btList.push({
                        name: String(d.name || d.deviceName || ""),
                        address: String(d.address || ""),
                        connected: !!d.connected,
                        paired: !!(d.paired || d.bonded)
                    });
                }
                extra.btEnabled = !!BluetoothService.btEnabled;
                extra.connectedName = String(BluetoothService.btConnectedName || "");
                extra.btDevices = btList;
                return root._ok(
                    "system",
                    action,
                    "Opened bluetooth panel (" + btList.length + " device(s))",
                    extra
                );
            }
            if (p === "sound") {
                const rawSinks = AudioService.audioSinks || [];
                const sinks = [];
                for (let i = 0; i < rawSinks.length && sinks.length < 10; i++) {
                    const s = rawSinks[i];
                    if (!s) continue;
                    sinks.push({
                        name: String(s.name || ""),
                        label: String(s.label || s.description || s.name || ""),
                        isDefault: String(s.name || "") === String(AudioService.defaultSinkName || "")
                    });
                }
                extra.volumePercent = AudioService.volumePercent;
                extra.audioMuted = !!AudioService.audioMuted;
                extra.micMuted = !!AudioService.micMuted;
                extra.audioSinks = sinks;
            }
            return root._ok("system", action, p === "close" ? "Closed system panel" : ("Opened " + p + " panel"), extra);
        }
        return root._err("Unknown system action '" + action + "'.");
    }

    function _dispatchFocus(action, args) {
        if (action === "start") {
            const m = String(args.mode || "").trim().toLowerCase();
            if (m === "focus" || m === "short" || m === "long") FocusService.setFocusMode(m);
            if (!FocusService.focusRunning) FocusService.toggleFocus();
            if (args.open === true) IslandState.openMode("focus");
            return root._ok("focus", action, "Focus timer started (" + FocusService.focusTimeText + ")", root.buildNotchPageContent("focus"));
        }
        if (action === "pause") {
            if (FocusService.focusRunning) FocusService.toggleFocus();
            return root._ok("focus", action, "Focus timer paused", root.buildNotchPageContent("focus"));
        }
        if (action === "toggle") {
            FocusService.toggleFocus();
            return root._ok("focus", action, FocusService.focusRunning ? "Focus timer running" : "Focus timer paused", root.buildNotchPageContent("focus"));
        }
        if (action === "reset") {
            FocusService.resetFocus();
            return root._ok("focus", action, "Focus timer reset", root.buildNotchPageContent("focus"));
        }
        if (action === "set_mode") {
            const m = String(args.mode || "").trim().toLowerCase();
            if (m !== "focus" && m !== "short" && m !== "long") {
                return root._err("Invalid focus mode. Use: focus, short, long.");
            }
            FocusService.setFocusMode(m);
            return root._ok("focus", action, "Focus mode set to " + m, root.buildNotchPageContent("focus"));
        }
        if (action === "status") {
            return root._ok("focus", action, FocusService.focusMode + " " + FocusService.focusTimeText, {
                mode: String(FocusService.focusMode || "focus"),
                running: !!FocusService.focusRunning,
                remainingText: String(FocusService.focusTimeText || ""),
                remainingSec: FocusService.focusRemainingSec,
                totalSec: FocusService.focusTotalSec
            });
        }
        return root._err("Unknown focus action '" + action + "'.");
    }

    function _dispatchCalendar(action, args) {
        if (action === "list") {
            const scope = String(args.scope || "").trim().toLowerCase();
            const monthArg = String(args.month || "").trim();
            if (scope === "month" || /^\d{4}-\d{2}$/.test(monthArg)) {
                const mSnap = root.buildCalendarMonthSnapshot(monthArg);
                return root._ok(
                    "calendar",
                    action,
                    mSnap.month + ": " + mSnap.activeRepeats.length + " repeating, " + mSnap.monthEvents.length + " events, " + mSnap.monthSpecials.length + " specials, " + mSnap.monthHolidays.length + " holiday(s)",
                    mSnap
                );
            }
            const dateArg = String(args.date || "").trim();
            const targetDate = /^\d{4}-\d{2}-\d{2}$/.test(dateArg)
                ? dateArg
                : (String(IslandState.calendarSelectedDate || "").trim() || CalendarService.todayDateString());
            const dSnap = root.buildCalendarDaySnapshot(targetDate);
            const parts = [];
            if (dSnap.scheduleCount > 0) parts.push(dSnap.scheduleCount + " class/event(s)");
            if (dSnap.todos.length > 0) parts.push(dSnap.todos.length + " todo(s)");
            if (dSnap.specials.length > 0) parts.push(dSnap.specials.length + " special(s)");
            if (dSnap.holiday) parts.push("holiday");
            const desc = parts.length > 0 ? parts.join(", ") : "empty";
            return root._ok("calendar", action, dSnap.date + " (" + dSnap.weekday + "): " + desc, dSnap);
        }
        if (action === "add") {
            if (!CalendarService._loaded) {
                CalendarService.refreshCalendar();
                return root._err("Calendar is still loading. Try again in a moment.");
            }
            const rawTitle = String(args.title || "").trim();
            if (!rawTitle) return root._err("Provide a title for the calendar item.");
            const isSpecial = !!args.special;
            const dateStr = String(args.date || "").trim() || CalendarService.todayDateString();
            const iconTok = String(args.icon || "").trim().toLowerCase();
            if (isSpecial) {
                if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) return root._err("Special date must use YYYY-MM-DD (e.g. 2000-01-08).");
                const fullTitle = iconTok ? (iconTok + " | " + rawTitle) : rawTitle;
                const col = iconTok === "anni" ? String(Theme.red) : (iconTok === "bd" ? String(Theme.mauve) : String(Theme.accent));
                const item = {
                    id: "spec-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
                    title: fullTitle,
                    color: col,
                    gcal: false,
                    date: "2000-" + dateStr.slice(5),
                    start: "",
                    end: "",
                    note: String(args.note || "").trim(),
                    tag: "special",
                    slots: [],
                    doneDates: ({})
                };
                CalendarService.upsertCalendarItem(item);
                return root._ok("calendar", action, "Added special date: " + rawTitle, { item: item });
            }
            const item = {
                id: "cal-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
                title: rawTitle,
                color: String(Theme.accent),
                gcal: false,
                date: dateStr,
                start: String(args.start || "").trim(),
                end: String(args.end || "").trim(),
                note: String(args.note || "").trim(),
                tag: String(args.tag || "Personal").trim() || "Personal",
                slots: [],
                doneDates: ({})
            };
            CalendarService.upsertCalendarItem(item);
            return root._ok("calendar", action, "Added: " + rawTitle, { item: item });
        }
        if (action === "toggle_done") {
            const found = root._findCalendarItem(args);
            if (!found.item) return root._err(found.error);
            const doneKey = String(args.date || "").trim() || CalendarService.todayDateString();
            CalendarService.toggleCalendarDoneKey(found.item.id, doneKey);
            return root._ok("calendar", action, "Toggled done: " + found.item.title, { id: found.item.id, date: doneKey });
        }
        if (action === "delete") {
            const found = root._findCalendarItem(args);
            if (!found.item) return root._err(found.error);
            CalendarService.deleteCalendarItem(found.item.id);
            return root._ok("calendar", action, "Deleted: " + found.item.title, { id: found.item.id });
        }
        if (action === "set_view") {
            let v = String(args.view || "").trim().toLowerCase();
            if (v === "agenda" || v === "timeline" || v === "week") v = "today";
            if (v === "manage" || v === "special") v = "repeat";
            if (v !== "today" && v !== "month" && v !== "repeat") {
                return root._err("Invalid calendar view. Use: today, month, or repeat.");
            }
            IslandState.enqueueCalendarCommand({ kind: "set_view", view: v });
            if (!IslandState.open || IslandState.activeTab !== "system") {
                IslandState.openMode("system");
            }
            return root._ok("calendar", action, "Calendar view: " + v, { view: v });
        }
        if (action === "navigate") {
            const dateStr = String(args.date || "").trim();
            const step = String(args.step || "").trim().toLowerCase();
            const count = Math.max(1, Math.min(365, Math.floor(Number(args.count || 1))));
            let viewArg = String(args.view || "").trim().toLowerCase();
            if (viewArg === "agenda" || viewArg === "timeline" || viewArg === "week") viewArg = "today";
            if (viewArg === "manage" || viewArg === "special") viewArg = "repeat";
            if (viewArg && viewArg !== "today" && viewArg !== "month" && viewArg !== "repeat") viewArg = "";
            if (!viewArg && /^\d{4}-\d{2}-\d{2}$/.test(dateStr)) viewArg = "today";

            const validSteps = ["today", "prev_day", "next_day", "prev_week", "next_week", "prev_month", "next_month"];
            if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr) && validSteps.indexOf(step) === -1) {
                return root._err("Provide step (today, prev_day, next_day, prev_week, next_week, prev_month, next_month) or date (YYYY-MM-DD).");
            }

            const baseKey = String(IslandState.calendarSelectedDate || "").trim() || CalendarService.todayDateString();
            let destDateKey = baseKey;
            if (/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) {
                destDateKey = dateStr;
            } else if (step === "today") {
                destDateKey = CalendarService.todayDateString();
            } else {
                const dt = CalLogic.parseDateKey(baseKey);
                if (step === "prev_day") dt.setDate(dt.getDate() - count);
                else if (step === "next_day") dt.setDate(dt.getDate() + count);
                else if (step === "prev_week") dt.setDate(dt.getDate() - (7 * count));
                else if (step === "next_week") dt.setDate(dt.getDate() + (7 * count));
                else if (step === "prev_month") dt.setMonth(dt.getMonth() - count);
                else if (step === "next_month") dt.setMonth(dt.getMonth() + count);
                destDateKey = CalLogic.formatDateKey(dt.getFullYear(), dt.getMonth(), dt.getDate());
            }

            IslandState.calendarSelectedDate = destDateKey;
            const cmd = { kind: "navigate", step: step, count: count, date: destDateKey };
            if (viewArg) cmd.view = viewArg;
            IslandState.enqueueCalendarCommand(cmd);
            if (!IslandState.open || IslandState.activeTab !== "system") {
                IslandState.openMode("system");
            }
            const dSnap = root.buildCalendarDaySnapshot(destDateKey);
            return root._ok(
                "calendar",
                action,
                "Calendar -> " + destDateKey + " (" + dSnap.weekday + "): " + dSnap.scheduleCount + " class/event(s), " + dSnap.specials.length + " special(s)",
                dSnap
            );
        }
        if (action === "scroll") {
            const dir = String(args.direction || "").trim().toLowerCase();
            const to = String(args.to || "").trim().toLowerCase();
            const hasHour = args.hour !== undefined && args.hour !== null && !isNaN(Number(args.hour));
            if (!hasHour && ["now", "top", "bottom"].indexOf(to) === -1 && dir !== "up" && dir !== "down") {
                return root._err("Provide direction (up/down), hour (0-23), or to (now/top/bottom).");
            }
            const cmd = { kind: "scroll" };
            if (hasHour) cmd.hour = Math.max(0, Math.min(23, Math.floor(Number(args.hour))));
            if (["now", "top", "bottom"].indexOf(to) !== -1) cmd.to = to;
            if (dir === "up" || dir === "down") {
                cmd.direction = dir;
                cmd.hours = Math.max(1, Math.min(12, Math.floor(Number(args.hours || 4))));
            }
            IslandState.enqueueCalendarCommand(cmd);
            if (!IslandState.open || IslandState.activeTab !== "system") {
                IslandState.openMode("system");
            }
            return root._ok("calendar", action, "Scrolled calendar timeline", cmd);
        }
        return root._err("Unknown calendar action '" + action + "'.");
    }

    function _resolveProcessTarget(args) {
        const plist = TaskMonitor.processes || [];
        const hasPid = args.pid !== undefined && args.pid !== null && !isNaN(Number(args.pid));
        const wantPid = hasPid ? Math.floor(Number(args.pid)) : 0;
        const nameQ = String(args.name || "").trim().toLowerCase();
        if (wantPid <= 0 && !nameQ) return { error: "Provide pid or process name." };

        let target = null;
        if (wantPid > 0) {
            for (let i = 0; i < plist.length; i++) {
                if (plist[i] && Number(plist[i].pid) === wantPid) { target = plist[i]; break; }
            }
            if (!target) target = { pid: wantPid, comm: "", rssKb: 0, cpu: 0, gpu: 0, state: "S", ppid: 0 };
        } else {
            const exact = [];
            const partial = [];
            for (let i = 0; i < plist.length; i++) {
                const p = plist[i];
                if (!p) continue;
                const c = String(p.comm || "").toLowerCase();
                if (c === nameQ) exact.push(p);
                else if (c.indexOf(nameQ) !== -1) partial.push(p);
            }
            const pool = exact.length > 0 ? exact : partial;
            if (pool.length === 0) return { error: "No running process matching '" + args.name + "'." };
            pool.sort((a, b) => Number(b.rssKb || 0) - Number(a.rssKb || 0));
            target = pool[0];
        }

        const tPid = Number(target.pid || 0);
        const children = [];
        for (let i = 0; i < plist.length && children.length < 15; i++) {
            const p = plist[i];
            if (p && Number(p.ppid || 0) === tPid && Number(p.pid || 0) !== tPid) {
                children.push({
                    pid: Number(p.pid || 0),
                    name: String(p.comm || ""),
                    cpuPct: Number(p.cpu || 0),
                    ramMb: Math.round(Number(p.rssKb || 0) / 1024),
                    gpuPct: Number(p.gpu || 0),
                    state: String(p.state || "S")
                });
            }
        }
        let hasWindow = false;
        const wins = Hyprland.toplevels ? Hyprland.toplevels.values : [];
        for (let i = 0; i < wins.length; i++) {
            const ipc = (wins[i] && wins[i].lastIpcObject) ? wins[i].lastIpcObject : null;
            if (ipc && Number(ipc.pid || 0) === tPid) { hasWindow = true; break; }
        }
        const avail = [];
        if (hasWindow) avail.push("focus_window");
        if (tPid > 0) {
            avail.push(String(target.state || "") === "T" ? "resume" : "suspend");
            avail.push("efficiency", "priority");
        }
        if (tPid > 1 && !root._isProtectedProc(target.comm)) {
            avail.push("end_task", "end_tree");
        }
        return { target: target, children: children, hasWindow: hasWindow, availableActions: avail };
    }

    function _dispatchMonitor(action, args) {
        if (action === "focus_peak") {
            const rawMetric = String(args.metric || "").trim().toLowerCase();
            let m = rawMetric || String(IslandState.monitorFocusMetric || "cpu");
            if (m === "overview" || !m) m = "cpu";
            if (["cpu", "memory", "disk", "network", "gpu"].indexOf(m) === -1) {
                return root._err("Invalid metric. Use: cpu, memory, disk, network, gpu.");
            }
            const r = String(args.range || "").trim().toLowerCase();
            const validRange = (["3m", "15m", "1h", "24h"].indexOf(r) !== -1) ? r : "";
            const peakIndex = Math.max(1, Math.min(3, Math.floor(Number(args.peak_index || 1))));
            const step = String(args.step || "").trim().toLowerCase();

            const meta = TaskMonitor.historyMeta || [];
            const rawSpikes = MonHist.topSpikesForMetric(meta, m, 3) || [];
            const spikesOut = [];
            for (let i = 0; i < rawSpikes.length; i++) {
                const sp = rawSpikes[i];
                const snap = MonHist.findSnapshotForIndex(meta, sp.index);
                const topArr = (snap && snap.snapEntry && snap.snapEntry.top && Array.isArray(snap.snapEntry.top[m]))
                    ? snap.snapEntry.top[m].slice(0, 3)
                    : [];
                spikesOut.push({
                    rank: i + 1,
                    timeLabel: String(sp.timeLabel || ""),
                    value: Number(sp.value || 0),
                    topConsumers: topArr
                });
            }

            IslandState.monitorFocusMetric = m;
            if (validRange) IslandState.monitorRange = validRange;
            IslandState.enqueueMonitorCommand({
                kind: "focus_peak",
                metric: m,
                range: validRange,
                peakIndex: peakIndex,
                step: step
            });
            IslandState.openMode("apps");
            const selected = (spikesOut.length >= peakIndex) ? spikesOut[peakIndex - 1] : null;
            return root._ok(
                "monitor",
                action,
                step === "clear"
                    ? ("Cleared " + m + " peak pin")
                    : (selected ? ("Pinned " + m + " peak #" + peakIndex + " (" + selected.value + " at " + selected.timeLabel + ")") : ("Focused " + m + " peak view")),
                { metric: m, range: IslandState.monitorRange, step: step, peakIndex: peakIndex, selectedSpike: selected, spikes: spikesOut }
            );
        }
        if (action === "list_processes") {
            const sortKey = String(args.sort || "cpu").trim().toLowerCase();
            const q = String(args.query || "").trim().toLowerCase();
            const limit = Math.max(1, Math.min(25, Math.floor(Number(args.limit || 12))));
            const plist = TaskMonitor.processes || [];
            const childCountByPid = ({});
            for (let i = 0; i < plist.length; i++) {
                const pp = Number((plist[i] && plist[i].ppid) || 0);
                if (pp > 0) childCountByPid[pp] = (childCountByPid[pp] || 0) + 1;
            }
            const winPids = ({});
            const wins = Hyprland.toplevels ? Hyprland.toplevels.values : [];
            for (let i = 0; i < wins.length; i++) {
                const ipc = (wins[i] && wins[i].lastIpcObject) ? wins[i].lastIpcObject : null;
                if (ipc && Number(ipc.pid || 0) > 0) winPids[Number(ipc.pid)] = true;
            }
            const filtered = [];
            for (let i = 0; i < plist.length; i++) {
                const p = plist[i];
                if (!p) continue;
                const nm = String(p.comm || "");
                if (q && nm.toLowerCase().indexOf(q) === -1 && String(p.pid || "").indexOf(q) === -1) continue;
                filtered.push(p);
            }
            filtered.sort((a, b) => {
                if (sortKey === "ram") return Number(b.rssKb || 0) - Number(a.rssKb || 0);
                if (sortKey === "disk") return (Number(b.diskReadBps || 0) + Number(b.diskWriteBps || 0)) - (Number(a.diskReadBps || 0) + Number(a.diskWriteBps || 0));
                if (sortKey === "net") return (Number(b.netRxBps || 0) + Number(b.netTxBps || 0)) - (Number(a.netRxBps || 0) + Number(a.netTxBps || 0));
                if (sortKey === "gpu") return Number(b.gpu || 0) - Number(a.gpu || 0);
                if (sortKey === "name") return String(a.comm || "").localeCompare(String(b.comm || ""));
                return Number(b.cpu || 0) - Number(a.cpu || 0);
            });
            const out = filtered.slice(0, limit).map(p => ({
                pid: Number(p.pid || 0),
                name: String(p.comm || ""),
                isApp: !!winPids[Number(p.pid || 0)],
                hasWindow: !!winPids[Number(p.pid || 0)],
                childCount: Number(childCountByPid[Number(p.pid || 0)] || 0),
                cpuPct: Number(p.cpu || 0),
                ramMb: Math.round(Number(p.rssKb || 0) / 1024),
                gpuPct: Number(p.gpu || 0),
                state: String(p.state || "S")
            }));
            IslandState.monitorFocusMetric = "";
            if (args.query !== undefined) IslandState.monitorFilterText = String(args.query || "").trim();
            IslandState.enqueueMonitorCommand({ kind: "list_processes", sort: sortKey, query: args.query });
            IslandState.openMode("apps");
            return root._ok("monitor", action, out.length + " process(es) sorted by " + sortKey, { sort: sortKey, processes: out });
        }
        if (action === "expand_process") {
            const res = root._resolveProcessTarget(args);
            if (res.error) return root._err(res.error);
            const t = res.target;
            const expanded = (args.expanded === undefined || args.expanded === null) ? null : !!args.expanded;
            IslandState.monitorFocusMetric = "";
            IslandState.enqueueMonitorCommand({ kind: "expand_process", pid: Number(t.pid || 0), name: String(t.comm || ""), expanded: expanded });
            IslandState.openMode("apps");
            return root._ok(
                "monitor",
                action,
                "Toggled expand for " + (t.comm || ("PID " + t.pid)) + " (" + res.children.length + " child proc(s))",
                { pid: Number(t.pid || 0), name: String(t.comm || ""), childCount: res.children.length, children: res.children }
            );
        }
        if (action === "inspect_process") {
            if (args.clear === true) {
                IslandState.enqueueMonitorCommand({ kind: "inspect_process", clear: true });
                return root._ok("monitor", action, "Cleared process inspector", { cleared: true });
            }
            const res = root._resolveProcessTarget(args);
            if (res.error) return root._err(res.error);
            const t = res.target;
            if (Number(t.pid || 0) > 0 && typeof TaskMonitor.inspectPid === "function") {
                TaskMonitor.inspectPid(Number(t.pid));
            }
            IslandState.monitorFocusMetric = "";
            IslandState.enqueueMonitorCommand({ kind: "inspect_process", pid: Number(t.pid || 0), name: String(t.comm || "") });
            IslandState.openMode("apps");
            return root._ok(
                "monitor",
                action,
                "Inspecting " + (t.comm || ("PID " + t.pid)),
                {
                    pid: Number(t.pid || 0),
                    name: String(t.comm || ""),
                    cpuPct: Number(t.cpu || 0),
                    ramMb: Math.round(Number(t.rssKb || 0) / 1024),
                    gpuPct: Number(t.gpu || 0),
                    state: String(t.state || "S"),
                    hasWindow: res.hasWindow,
                    childCount: res.children.length,
                    availableActions: res.availableActions
                }
            );
        }
        if (action === "open_menu") {
            if (args.close === true) {
                IslandState.enqueueMonitorCommand({ kind: "open_menu", close: true });
                return root._ok("monitor", action, "Closed process menu", { closed: true });
            }
            const res = root._resolveProcessTarget(args);
            if (res.error) return root._err(res.error);
            const t = res.target;
            IslandState.monitorFocusMetric = "";
            IslandState.enqueueMonitorCommand({ kind: "open_menu", pid: Number(t.pid || 0), name: String(t.comm || "") });
            IslandState.openMode("apps");
            return root._ok(
                "monitor",
                action,
                "Opened menu for " + (t.comm || ("PID " + t.pid)),
                { pid: Number(t.pid || 0), name: String(t.comm || ""), hasWindow: res.hasWindow, state: String(t.state || "S"), availableActions: res.availableActions }
            );
        }
        if (action === "process_action") {
            const act = String(args.menu_action || "").trim().toLowerCase();
            if (["focus_window", "suspend", "resume", "efficiency", "priority", "end_task", "end_tree"].indexOf(act) === -1) {
                return root._err("Invalid menu_action. Use: focus_window, suspend, resume, efficiency, priority, end_task, end_tree.");
            }
            if ((act === "end_task" || act === "end_tree") && args.confirm !== true) {
                return root._err("Pass confirm=true after asking the user before ending a process or tree.", { requiresConfirmation: true });
            }
            const res = root._resolveProcessTarget(args);
            if (res.error) return root._err(res.error);
            const t = res.target;
            const pid = Number(t.pid || 0);
            if ((act === "suspend" || act === "end_task" || act === "end_tree") && (pid <= 1 || root._isProtectedProc(t.comm))) {
                return root._err("Protected system process '" + (t.comm || pid) + "' cannot be modified.");
            }
            const niceVal = Math.max(-10, Math.min(19, Math.floor(Number(args.nice || 0))));
            IslandState.enqueueMonitorCommand({
                kind: "process_action",
                pid: pid,
                name: String(t.comm || ""),
                menuAction: act,
                nice: niceVal
            });
            IslandState.openMode("apps");
            return root._ok(
                "monitor",
                action,
                "Triggered " + act + " on " + (t.comm || ("PID " + pid)),
                { pid: pid, name: String(t.comm || ""), menuAction: act, nice: niceVal }
            );
        }
        if (action === "summary") {
            const plist = TaskMonitor.processes || [];
            const topCpu = plist.slice().sort((a, b) => Number(b.cpu || 0) - Number(a.cpu || 0)).slice(0, 5).map(p => ({
                pid: p.pid, name: String(p.comm || ""), cpuPct: Number(p.cpu || 0), ramMb: Math.round(Number(p.rssKb || 0) / 1024), gpuPct: Number(p.gpu || 0)
            }));
            const topRam = plist.slice().sort((a, b) => Number(b.rssKb || 0) - Number(a.rssKb || 0)).slice(0, 5).map(p => ({
                pid: p.pid, name: String(p.comm || ""), ramMb: Math.round(Number(p.rssKb || 0) / 1024), cpuPct: Number(p.cpu || 0)
            }));
            return root._ok("monitor", action, "CPU " + Math.round(TaskMonitor.cpuPct) + "% · RAM " + Math.round(TaskMonitor.ramPct) + "% · GPU " + Math.round(TaskMonitor.gpuPct) + "%", {
                cpuPct: Math.round(Number(TaskMonitor.cpuPct || 0) * 10) / 10,
                ramPct: Math.round(Number(TaskMonitor.ramPct || 0) * 10) / 10,
                ramUsedGb: Math.round(Number(TaskMonitor.ramUsedGb || 0) * 100) / 100,
                ramTotalGb: Math.round(Number(TaskMonitor.ramTotalGb || 0) * 100) / 100,
                gpuPct: Math.round(Number(TaskMonitor.gpuPct || 0) * 10) / 10,
                tempC: TaskMonitor.tempC,
                batWatts: Math.round(Number(TaskMonitor.batWatts || 0) * 10) / 10,
                procsTotal: TaskMonitor.procsTotal,
                paused: !!TaskMonitor.paused,
                anomalies: TaskMonitor.procAnomalies || ({}),
                nvmeSmart: TaskMonitor.nvmeSmart || ({}),
                topCpu: topCpu,
                topRam: topRam
            });
        }
        if (action === "unfocus") {
            IslandState.monitorFocusMetric = "";
            IslandState.enqueueMonitorCommand({ kind: "focus_peak", step: "clear" });
            IslandState.monitorCommandSerial += 1;
            IslandState.openMode("apps");
            return root._ok("monitor", action, "Monitor view: overview", { metric: "", range: IslandState.monitorRange });
        }
        if (action === "focus_metric") {
            const m = String(args.metric || "").trim().toLowerCase();
            if (["cpu", "memory", "disk", "network", "gpu", "overview", "none", "all", ""].indexOf(m) === -1) {
                return root._err("Invalid metric. Use: cpu, memory, disk, network, gpu, overview.");
            }
            const clearFocus = (m === "" || m === "overview" || m === "none" || m === "all");
            IslandState.monitorFocusMetric = clearFocus ? "" : m;
            if (clearFocus) {
                IslandState.enqueueMonitorCommand({ kind: "focus_peak", step: "clear" });
            }
            const r = String(args.range || "").trim().toLowerCase();
            if (["3m", "15m", "1h", "24h"].indexOf(r) !== -1) IslandState.monitorRange = r;
            IslandState.monitorCommandSerial += 1;
            IslandState.openMode("apps");
            return root._ok("monitor", action, "Monitor view: " + (clearFocus ? "overview" : m), { metric: IslandState.monitorFocusMetric, range: IslandState.monitorRange });
        }
        if (action === "set_range") {
            const r = String(args.range || "").trim().toLowerCase();
            if (["3m", "15m", "1h", "24h"].indexOf(r) === -1) {
                return root._err("Invalid range. Use: 3m, 15m, 1h, 24h.");
            }
            IslandState.monitorRange = r;
            IslandState.monitorCommandSerial += 1;
            return root._ok("monitor", action, "Monitor range: " + r, { range: r });
        }
        if (action === "filter") {
            const q = String(args.query || "").trim();
            IslandState.monitorFocusMetric = "";
            IslandState.monitorFilterText = q;
            IslandState.monitorCommandSerial += 1;
            IslandState.openMode("apps");
            return root._ok("monitor", action, q ? ("Filtered Monitor: " + q) : "Cleared Monitor filter", { query: q });
        }
        if (action === "pause") {
            TaskMonitor.paused = true;
            return root._ok("monitor", action, "Monitor paused", { paused: true });
        }
        if (action === "resume") {
            TaskMonitor.paused = false;
            TaskMonitor.requestFullSample(true);
            return root._ok("monitor", action, "Monitor resumed", { paused: false });
        }
        if (action === "nvme_smart") {
            TaskMonitor.fetchNvmeSmart(true);
            return root._ok("monitor", action, "NVMe SMART refreshed", { nvmeSmart: TaskMonitor.nvmeSmart || ({}) });
        }
        if (action === "signal_process") {
            const sigName = String(args.signal || "term").trim().toLowerCase();
            let sigFlag = "-TERM";
            if (sigName === "stop" || sigName === "suspend") sigFlag = "-STOP";
            else if (sigName === "cont" || sigName === "resume") sigFlag = "-CONT";
            else if (sigName === "kill") sigFlag = "-KILL";
            else if (sigName !== "term") return root._err("Invalid signal. Use: term, kill, stop, cont.");
            if ((sigName === "term" || sigName === "kill") && args.confirm !== true) {
                return root._err("Pass confirm=true after asking the user before terminating a process.", { requiresConfirmation: true });
            }

            const plist = TaskMonitor.processes || [];
            let target = null;
            if (args.pid !== undefined && args.pid !== null && !isNaN(Number(args.pid))) {
                const wantPid = Math.floor(Number(args.pid));
                if (wantPid <= 1) return root._err("Refusing to signal PID <= 1.");
                for (let i = 0; i < plist.length; i++) {
                    if (plist[i] && Number(plist[i].pid) === wantPid) { target = plist[i]; break; }
                }
                if (!target) target = { pid: wantPid, comm: "" };
            } else {
                const nameQ = String(args.name || "").trim().toLowerCase();
                if (!nameQ) return root._err("Provide pid or process name.");
                const matches = [];
                for (let i = 0; i < plist.length; i++) {
                    const p = plist[i];
                    if (p && String(p.comm || "").toLowerCase() === nameQ) matches.push(p);
                }
                if (matches.length === 0) return root._err("No running process named '" + args.name + "'.");
                if (matches.length > 1) return root._err("Multiple PIDs named '" + args.name + "'. Pass a specific pid.");
                target = matches[0];
            }
            if (root._isProtectedProc(target.comm)) {
                return root._err("Protected system process '" + target.comm + "' cannot be signaled.");
            }
            Quickshell.execDetached(["kill", sigFlag, String(target.pid)]);
            return root._ok("monitor", action, "Sent " + sigFlag + " to PID " + target.pid + (target.comm ? (" (" + target.comm + ")") : ""), { pid: target.pid, comm: target.comm, signal: sigFlag });
        }
        return root._err("Unknown monitor action '" + action + "'.");
    }

    function _dispatchClip(action, args) {
        if (action === "list" || action === "search") {
            const q = String(args.query || "").trim().toLowerCase();
            const rawFilter = String(args.filter || "").trim().toLowerCase();
            let f = rawFilter || "all";
            if (f === "image") f = "images";
            else if (f === "pin") f = "pinned";
            else if (f === "txt") f = "text";
            const limit = Math.max(1, Math.min(25, Math.floor(Number(args.limit || 10))));
            const list = ClipboardService.items || [];
            const out = [];
            for (let i = 0; i < list.length && out.length < limit; i++) {
                const it = list[i];
                if (!it) continue;
                if (f === "pinned" && !it.pinned) continue;
                if (f === "images" && !it.isImage) continue;
                if (f === "text" && it.isImage) continue;
                if (q && (it.isImage || String(it.preview || "").toLowerCase().indexOf(q) === -1)) continue;
                out.push({
                    index: i,
                    id: String(it.id || ""),
                    isImage: !!it.isImage,
                    pinned: !!it.pinned,
                    preview: root.clipText(it.preview || "", 120)
                });
            }
            if (args.open === true || IslandState.activeTab === "clip" || rawFilter.length > 0) {
                IslandState.clipFilterTarget = f;
                IslandState.clipQueryTarget = String(args.query || "").trim();
                IslandState.clipCommandSerial += 1;
            }
            if (args.open === true) {
                IslandState.openMode("clip");
            }
            return root._ok("clip", action, out.length + " clipboard items", { items: out, filter: f });
        }
        if (action === "copy") {
            const it = root._findClipItem(args);
            if (!it) return root._err("Clipboard item not found.");
            ClipboardService.copyItem(it);
            return root._ok("clip", action, "Copied item to clipboard", { id: String(it.id || "") });
        }
        if (action === "pin" || action === "toggle_pin") {
            const it = root._findClipItem(args);
            if (!it) return root._err("Clipboard item not found.");
            ClipboardService.togglePin(it);
            return root._ok("clip", action, "Toggled pin on clipboard item", { id: String(it.id || "") });
        }
        if (action === "delete") {
            const it = root._findClipItem(args);
            if (!it) return root._err("Clipboard item not found.");
            ClipboardService.deleteItem(it);
            return root._ok("clip", action, "Deleted clipboard item", { id: String(it.id || "") });
        }
        if (action === "clear") {
            if (args.confirm !== true) {
                return root._err("Pass confirm=true after asking the user before clearing clipboard history.", { requiresConfirmation: true });
            }
            ClipboardService.clearHistory();
            return root._ok("clip", action, "Clipboard history cleared", { count: 0 });
        }
        return root._err("Unknown clip action '" + action + "'.");
    }

    function _dispatchSearch(action, args) {
        if (action === "calc") {
            const expr = String(args.expression || "").trim();
            if (!expr) return root._err("Provide a math expression.");
            const arr = SearchService.evalCalc(expr);
            const first = (arr && arr.length > 0) ? arr[0] : null;
            const val = first && first.payload ? String(first.payload) : "";
            if (!val) return root._err("Invalid math expression.");
            return root._ok("search", action, expr + " = " + val, { expression: expr, result: val });
        }
        if (action === "query") {
            const q = String(args.query || "").trim();
            const hits = SearchService.queryResults(q).slice(0, 6).map(it => ({
                kind: String(it.kind || ""),
                title: root.clipText(it.title || "", 80),
                subtitle: root.clipText(it.subtitle || "", 80)
            }));
            if (args.open === true) {
                IslandState.openMode("search");
                IslandState.initialQuery = q;
            }
            return root._ok("search", action, hits.length + " search results", { query: q, results: hits });
        }
        if (action === "run") {
            const q = String(args.query || "").trim();
            if (!q) return root._err("Provide a search query to run.");
            const hits = SearchService.queryResults(q);
            if (!hits || hits.length === 0) return root._err("No match found for '" + q + "'.");
            SearchService.executeItem(hits[0]);
            return root._ok("search", action, "Executed: " + String(hits[0].title || q), { title: String(hits[0].title || "") });
        }
        return root._err("Unknown search action '" + action + "'.");
    }

    function _dispatchAgentChat(action, args) {
        if (action === "approve") {
            const res = PromptController.handlePromptAction("accept");
            return root._ok("agent_chat", action, "Approval accepted", { result: res });
        }
        if (action === "deny") {
            const res = PromptController.handlePromptAction("deny");
            return root._ok("agent_chat", action, "Approval denied", { result: res });
        }
        if (action === "skip_question") {
            if (!MissionControlService.urgentQuestion) return root._err("No pending agent question.");
            PromptController.skipQuestion(MissionControlService.urgentQuestion);
            return root._ok("agent_chat", action, "Skipped agent question", {});
        }
        if (action === "new_chat") {
            ChatService.createNewThread();
            if (args.open === true) IslandState.openMode("chat");
            return root._ok("agent_chat", action, "Started new chat thread", {});
        }
        if (action === "new_agent") {
            AgentService.startNewAgentChat();
            if (args.open === true) IslandState.openMode("agents");
            return root._ok("agent_chat", action, "Started new agent session", {});
        }
        if (action === "switch_chat") {
            const id = String(args.id || "").trim();
            const titleQ = String(args.title || "").trim().toLowerCase();
            const threads = ChatService.chatThreads || [];
            let target = null;
            for (let i = 0; i < threads.length; i++) {
                const th = threads[i];
                if (!th) continue;
                if (id && String(th.id) === id) { target = th; break; }
                if (titleQ && String(th.title || "").toLowerCase().indexOf(titleQ) !== -1) { target = th; break; }
            }
            if (!target) return root._err("No matching chat thread found.");
            ChatService.selectThread(String(target.id));
            if (args.open === true) IslandState.openMode("chat");
            return root._ok("agent_chat", action, "Switched chat to " + String(target.title || target.id), { id: String(target.id) });
        }
        if (action === "set_agent_model") {
            const qRaw = String(args.model || "").trim();
            const qLow = qRaw.toLowerCase();
            if (!qLow) return root._err("Provide a model name or id (e.g. helium, neon, carbon, orchestrator).");
            const models = AgentService.agyModels || [];
            let match = null;
            for (let i = 0; i < models.length; i++) {
                const m = models[i];
                if (!m || !m.id) continue;
                const mid = String(m.id).toLowerCase();
                const mlbl = String(m.label || m.name || "").toLowerCase();
                if (mid === qLow) { match = m; break; }
                if (!match && (mid.indexOf(qLow) !== -1 || mlbl.indexOf(qLow) !== -1)) match = m;
            }
            if (!match) {
                const avail = models.slice(0, 12).map(m => ({ id: String(m.id || ""), label: String(m.label || m.name || m.id || "") }));
                return root._err("No matching agent model for '" + qRaw + "'.", { availableModels: avail });
            }
            AgentService.selectModel(String(match.id));
            if (args.open === true) IslandState.openMode("agents");
            return root._ok(
                "agent_chat",
                action,
                "Agent model: " + String(match.label || match.id),
                { id: String(match.id), label: String(match.label || match.name || match.id) }
            );
        }
        if (action === "close_chat_tab") {
            const threads = ChatService.chatThreads || [];
            if (args.all === true) {
                const open = ChatService.openChatTabIds || ({});
                let closed = 0;
                for (let i = 0; i < threads.length; i++) {
                    const th = threads[i];
                    if (th && th.id && open[th.id] === true) {
                        ChatService.closeChatTab(String(th.id));
                        closed += 1;
                    }
                }
                return root._ok("agent_chat", action, "Closed " + closed + " chat tab(s) (saved in History)", { closedCount: closed });
            }
            const id = String(args.id || "").trim();
            const titleQ = String(args.title || "").trim().toLowerCase();
            let target = null;
            if (id || titleQ) {
                for (let i = 0; i < threads.length; i++) {
                    const th = threads[i];
                    if (!th) continue;
                    if (id && String(th.id) === id) { target = th; break; }
                    if (titleQ && String(th.title || "").toLowerCase().indexOf(titleQ) !== -1) { target = th; break; }
                }
                if (!target) return root._err("No matching chat tab found.");
            } else {
                target = ChatService.activeThread;
            }
            if (!target || !target.id || target.id === "draft-thread") {
                return root._err("No active chat tab to close.");
            }
            ChatService.closeChatTab(String(target.id));
            return root._ok("agent_chat", action, "Closed chat tab: " + String(target.title || target.id), { id: String(target.id) });
        }
        if (action === "delete_chat") {
            if (args.confirm !== true) {
                return root._err("Pass confirm=true after asking the user before deleting a chat.", { requiresConfirmation: true });
            }
            const id = String(args.id || "").trim();
            const titleQ = String(args.title || "").trim().toLowerCase();
            const threads = ChatService.chatThreads || [];
            let target = null;
            if (id || titleQ) {
                for (let i = 0; i < threads.length; i++) {
                    const th = threads[i];
                    if (!th) continue;
                    if (id && String(th.id) === id) { target = th; break; }
                    if (titleQ && String(th.title || "").toLowerCase().indexOf(titleQ) !== -1) { target = th; break; }
                }
                if (!target) return root._err("No matching chat thread found.");
            } else {
                target = ChatService.activeThread;
            }
            if (!target || !target.id || target.id === "draft-thread") {
                return root._err("No active chat thread to delete.");
            }
            ChatService.deleteThread(String(target.id));
            return root._ok("agent_chat", action, "Deleted chat: " + String(target.title || target.id), { id: String(target.id) });
        }
        return root._err("Unknown agent_chat action '" + action + "'.");
    }

    function dispatchAction(payloadJson) {
        let obj = null;
        try {
            obj = JSON.parse(String(payloadJson || "{}"));
        } catch (e) {
            return root._err("Invalid JSON payload: " + String(e));
        }
        if (!obj || typeof obj !== "object") return root._err("Action payload must be a JSON object.");
        const domain = String(obj.domain || "").trim().toLowerCase();
        const action = String(obj.action || "").trim().toLowerCase();
        if (!domain || !action) return root._err("Both 'domain' and 'action' are required.");
        if (domain === "system") return root._dispatchSystem(action, obj);
        if (domain === "focus") return root._dispatchFocus(action, obj);
        if (domain === "calendar") return root._dispatchCalendar(action, obj);
        if (domain === "monitor") return root._dispatchMonitor(action, obj);
        if (domain === "clip") return root._dispatchClip(action, obj);
        if (domain === "search") return root._dispatchSearch(action, obj);
        if (domain === "agent_chat") return root._dispatchAgentChat(action, obj);
        return root._err("Unknown domain '" + domain + "'. Valid: system, focus, calendar, monitor, clip, search, agent_chat.");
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
