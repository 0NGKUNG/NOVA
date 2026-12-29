import QtQuick
import "../config"
import "../utils/CalendarLogic.js" as CalLogic
import "."

// Calendar domain IPC action dispatcher for IslandIpc.
QtObject {
    id: root

    property var snapshots: null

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

    function dispatchCalendar(action, args) {
        if (action === "list") {
            const scope = String(args.scope || "").trim().toLowerCase();
            const monthArg = String(args.month || "").trim();
            if (scope === "month" || /^\d{4}-\d{2}$/.test(monthArg)) {
                const mSnap = root.snapshots.buildCalendarMonthSnapshot(monthArg);
                return root.snapshots.ok(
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
            const dSnap = root.snapshots.buildCalendarDaySnapshot(targetDate);
            const parts = [];
            if (dSnap.scheduleCount > 0) parts.push(dSnap.scheduleCount + " class/event(s)");
            if (dSnap.todos.length > 0) parts.push(dSnap.todos.length + " todo(s)");
            if (dSnap.specials.length > 0) parts.push(dSnap.specials.length + " special(s)");
            if (dSnap.holiday) parts.push("holiday");
            const desc = parts.length > 0 ? parts.join(", ") : "empty";
            return root.snapshots.ok("calendar", action, dSnap.date + " (" + dSnap.weekday + "): " + desc, dSnap);
        }
        if (action === "add") {
            if (!CalendarService._loaded) {
                CalendarService.refreshCalendar();
                return root.snapshots.err("Calendar is still loading. Try again in a moment.");
            }
            const rawTitle = String(args.title || "").trim();
            if (!rawTitle) return root.snapshots.err("Provide a title for the calendar item.");
            const isSpecial = !!args.special;
            const dateStr = String(args.date || "").trim() || CalendarService.todayDateString();
            const iconTok = String(args.icon || "").trim().toLowerCase();
            if (isSpecial) {
                if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) return root.snapshots.err("Special date must use YYYY-MM-DD (e.g. 2000-01-08).");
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
                return root.snapshots.ok("calendar", action, "Added special date: " + rawTitle, { item: item });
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
            return root.snapshots.ok("calendar", action, "Added: " + rawTitle, { item: item });
        }
        if (action === "toggle_done") {
            const found = root._findCalendarItem(args);
            if (!found.item) return root.snapshots.err(found.error);
            const doneKey = String(args.date || "").trim() || CalendarService.todayDateString();
            CalendarService.toggleCalendarDoneKey(found.item.id, doneKey);
            return root.snapshots.ok("calendar", action, "Toggled done: " + found.item.title, { id: found.item.id, date: doneKey });
        }
        if (action === "delete") {
            const found = root._findCalendarItem(args);
            if (!found.item) return root.snapshots.err(found.error);
            CalendarService.deleteCalendarItem(found.item.id);
            return root.snapshots.ok("calendar", action, "Deleted: " + found.item.title, { id: found.item.id });
        }
        if (action === "set_view") {
            let v = String(args.view || "").trim().toLowerCase();
            if (v === "agenda" || v === "timeline" || v === "week") v = "today";
            if (v === "manage" || v === "special") v = "repeat";
            if (v !== "today" && v !== "month" && v !== "repeat") {
                return root.snapshots.err("Invalid calendar view. Use: today, month, or repeat.");
            }
            IslandState.enqueueCalendarCommand({ kind: "set_view", view: v });
            if (!IslandState.open || IslandState.activeTab !== "system") {
                IslandState.openMode("system");
            }
            return root.snapshots.ok("calendar", action, "Calendar view: " + v, { view: v });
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
                return root.snapshots.err("Provide step (today, prev_day, next_day, prev_week, next_week, prev_month, next_month) or date (YYYY-MM-DD).");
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
            const dSnap = root.snapshots.buildCalendarDaySnapshot(destDateKey);
            return root.snapshots.ok(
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
                return root.snapshots.err("Provide direction (up/down), hour (0-23), or to (now/top/bottom).");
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
            return root.snapshots.ok("calendar", action, "Scrolled calendar timeline", cmd);
        }
        return root.snapshots.err("Unknown calendar action '" + action + "'.");
    }
}
