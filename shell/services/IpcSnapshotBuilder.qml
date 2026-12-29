import QtQuick
import "../config"
import "../utils/CalendarLogic.js" as CalLogic
import "."

// Snapshot serializer & standard IPC response builders for IslandIpc.
QtObject {
    id: root

    function clipText(val, maxLen) {
        const s = String(val === undefined || val === null ? "" : val).replace(/\s+/g, " ").trim();
        return s.length > maxLen ? (s.slice(0, maxLen) + "…") : s;
    }

    function ok(domain, action, summary, state) {
        return JSON.stringify({
            ok: true,
            domain: domain,
            action: action,
            summary: summary || "Done",
            state: state || ({})
        });
    }

    function err(msg, extra) {
        const out = { ok: false, error: String(msg || "Action failed") };
        if (extra && typeof extra === "object") {
            const keys = Object.keys(extra);
            for (let i = 0; i < keys.length; i++) out[keys[i]] = extra[keys[i]];
        }
        return JSON.stringify(out);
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
}
