import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import Quickshell.Services.UPower
import Quickshell.Widgets
import "../../config"
import "../../services"
import "ThaiHolidays.js" as ThaiHolidays
import "system"

// Modular Bento System Control Center (988x370 — balanced 316 | 316 | 316):
// Left (316):   Today/Week Agenda <-> Full Month Calendar View (inline quick-add + event dots)
// Center (316): 2x2 Selector Pills (55px) · Sliders + Wave Battery (88px) · 4x2 Icon Toggles (61px = 128px)
// Right (316):  Notifications <-> Wi-Fi / Bluetooth / Sound / Display Switcher (212px) · Media Player (128px)
Item {
    id: root

    readonly property int preferredWidth: 988
    readonly property int preferredHeight: 370
    property var panelWindow: null



    // ---- Calendar Today / Month View State & Helpers ----
    readonly property var calShortMonths: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    readonly property var calFullMonths: ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    readonly property var calShortDays: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    readonly property var calWeekdays: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    property string calViewMode: "today" // "today" | "month" | "repeat"
    property bool _calHoverFocused: false
    property bool _calModeTransitioning: false

    Timer {
        id: calModeTransTimer
        interval: 260
        repeat: false
        onTriggered: root._calModeTransitioning = false
    }
    property bool calRepEditing: false
    property string calRepEditId: ""
    property var calRepEditObj: null
    property var calRepDays: []
    property string calRepColor: "#89b4fa"
    property string calRepError: ""
    property string calRepTab: "active" // "active" | "archive" | "special"
    property string calRepConfirmDeleteId: ""
    property bool calSpecEditing: false
    property string calSpecEditId: ""
    property var calSpecEditObj: null
    property string calSpecColor: "#cba6f7"
    property string calSpecError: ""

    Timer {
        id: calRepDelTimer
        interval: 3000
        repeat: false
        onTriggered: root.calRepConfirmDeleteId = ""
    }
    property int calYear: new Date().getFullYear()
    property int calMonth: new Date().getMonth()
    property string calTodayKey: calFormatDateKey(new Date().getFullYear(), new Date().getMonth(), new Date().getDate())
    property string calSelectedDateKey: calFormatDateKey(new Date().getFullYear(), new Date().getMonth(), new Date().getDate())
    property bool showQuickAddTask: false
    property string calEditingItemId: ""
    property var calEditingItemObj: null
    property string calExpandedFlagTime: ""
    readonly property var calColorChoices: ["#89b4fa", "#a6e3a1", "#f9e2af", "#cba6f7", "#89dceb", "#fab387", "#f38ba8"]
    property string calPickedColor: "#89b4fa"
    property bool calColorPickerOpen: false
    property string calInputError: ""

    Timer {
        id: calInputErrTimer
        interval: 2800
        repeat: false
        onTriggered: root.calInputError = ""
    }
    property int calNowMinutes: (new Date().getHours() * 60 + new Date().getMinutes())
    readonly property int calTimelineStartHour: 0
    readonly property int calTimelineEndHour: 24
    readonly property int calTimelineEndMinutes: 23 * 60 + 59
    readonly property real calHourHeight: 30.0

    function calPad2(n) {
        return n < 10 ? ("0" + n) : String(n);
    }

    function calFormatDateKey(year, monthIndex, day) {
        return year + "-" + calPad2(monthIndex + 1) + "-" + calPad2(day);
    }

    function calParseDateKey(key) {
        const parts = String(key || "").split("-");
        const y = parseInt(parts[0], 10) || new Date().getFullYear();
        const m = parseInt(parts[1], 10) || 1;
        const d = parseInt(parts[2], 10) || 1;
        return new Date(y, m - 1, d);
    }

    function calBuildMonthCells(year, monthIndex) {
        const firstDow = new Date(year, monthIndex, 1).getDay();
        let leading = (firstDow + 6) % 7; // Monday start
        const daysInMonth = new Date(year, monthIndex + 1, 0).getDate();
        // If 2 full trailing rows are empty (e.g. Feb 2027), center the month with 1 row before & 1 after
        if (leading + daysInMonth <= 28) leading += 7;
        const prevMonthDays = new Date(year, monthIndex, 0).getDate();

        const cells = [];
        for (let i = leading - 1; i >= 0; i--) {
            const pm = monthIndex === 0 ? 11 : monthIndex - 1;
            const py = monthIndex === 0 ? year - 1 : year;
            const d = prevMonthDays - i;
            cells.push({ day: d, key: calFormatDateKey(py, pm, d), muted: true });
        }
        for (let d = 1; d <= daysInMonth; d++) {
            cells.push({ day: d, key: calFormatDateKey(year, monthIndex, d), muted: false });
        }
        let nextD = 1;
        while (cells.length < 42) {
            const nm = monthIndex === 11 ? 0 : monthIndex + 1;
            const ny = monthIndex === 11 ? year + 1 : year;
            cells.push({ day: nextD, key: calFormatDateKey(ny, nm, nextD), muted: true });
            nextD++;
        }
        return cells;
    }

    function calStepMonth(delta) {
        let m = root.calMonth + delta;
        let y = root.calYear;
        if (m < 0) { m = 11; y -= 1; }
        else if (m > 11) { m = 0; y += 1; }
        root.calYear = y;
        root.calMonth = m;
    }

    function calStepDay(delta) {
        const dt = root.calParseDateKey(root.calSelectedDateKey);
        dt.setDate(dt.getDate() + delta);
        root.calYear = dt.getFullYear();
        root.calMonth = dt.getMonth();
        root.calSelectedDateKey = root.calFormatDateKey(root.calYear, root.calMonth, dt.getDate());
    }

    function calSelectDateKey(dateKey, closeMonth) {
        const dt = root.calParseDateKey(dateKey);
        root.calSelectedDateKey = root.calFormatDateKey(dt.getFullYear(), dt.getMonth(), dt.getDate());
        root.calYear = dt.getFullYear();
        root.calMonth = dt.getMonth();
        if (closeMonth && root.calViewMode === "month") root.calViewMode = "today";
        Qt.callLater(root.ensureCalNavFocus);
    }

    function calResetToday() {
        const now = new Date();
        root.calYear = now.getFullYear();
        root.calMonth = now.getMonth();
        root.calTodayKey = root.calFormatDateKey(root.calYear, root.calMonth, now.getDate());
        root.calSelectedDateKey = root.calTodayKey;
    }

    function calTimeSortMinutes(raw) {
        const s = String(raw || "").trim();
        if (!s) return 24 * 60 + 1;
        const m = s.match(/^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/i);
        if (!m) return 24 * 60 + 1;
        let h = parseInt(m[1], 10);
        const min = m[2] ? parseInt(m[2], 10) : 0;
        const mer = m[3] ? m[3].toLowerCase() : "";
        if (mer === "am") h = h === 12 ? 0 : h;
        else if (mer === "pm") h = h === 12 ? 12 : h + 12;
        if (isNaN(h) || isNaN(min) || h < 0 || h > 23 || min < 0 || min > 59) return 24 * 60 + 1;
        return h * 60 + min;
    }

    function calFormatTimeSpan(start, end) {
        const s = String(start || "").trim();
        const e = String(end || "").trim();
        if (!s) return "";
        if (!e) return s;
        return s + "–" + e;
    }

    function calIsValidDateKey(raw) {
        const s = String(raw || "").trim();
        if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
        const parts = s.split("-");
        const y = parseInt(parts[0], 10);
        const m = parseInt(parts[1], 10) - 1;
        const d = parseInt(parts[2], 10);
        const dt = new Date(y, m, d);
        return dt.getFullYear() === y && dt.getMonth() === m && dt.getDate() === d;
    }

    function calYesterdayKey() {
        const dt = root.calParseDateKey(root.calTodayKey);
        dt.setDate(dt.getDate() - 1);
        return root.calFormatDateKey(dt.getFullYear(), dt.getMonth(), dt.getDate());
    }

    function calToList(v) {
        if (!v || typeof v === "string" || typeof v.length !== "number") return [];
        const out = [];
        for (let i = 0; i < v.length; i++) out.push(v[i]);
        return out;
    }

    // Persists optional repeat bounds (from/until/skip/archived) inside slot.note so nova-daemon keeps them across saves
    function calSlotMeta(item, slot) {
        const meta = { from: "", until: "", skip: [], archived: false };
        if (slot && typeof slot.note === "string") {
            const raw = slot.note.trim();
            if (raw.charAt(0) === "{") {
                try {
                    const parsed = JSON.parse(raw);
                    if (parsed && typeof parsed === "object") {
                        if (parsed.from) meta.from = String(parsed.from).trim();
                        if (parsed.until) meta.until = String(parsed.until).trim();
                        if (parsed.skip) meta.skip = root.calToList(parsed.skip).map(String);
                        if (parsed.archived) meta.archived = true;
                    }
                } catch (e) {}
            }
        }
        if (!meta.from && ((slot && slot.startDate) || (item && item.startDate))) {
            meta.from = String((slot && slot.startDate) || (item && item.startDate)).trim();
        }
        if (!meta.until && ((slot && slot.until) || (item && item.until))) {
            meta.until = String((slot && slot.until) || (item && item.until)).trim();
        }
        if (meta.skip.length === 0) {
            const s = (slot && slot.skipDates) ? root.calToList(slot.skipDates) : ((item && item.skipDates) ? root.calToList(item.skipDates) : []);
            if (s.length > 0) meta.skip = s.map(String);
        }
        return meta;
    }

    function calEncodeSlotMeta(fromKey, untilKey, skipArr, archived) {
        const obj = {};
        if (fromKey) obj.from = String(fromKey).trim();
        if (untilKey) obj.until = String(untilKey).trim();
        const skips = root.calToList(skipArr);
        if (skips.length > 0) obj.skip = skips.map(String);
        if (archived) obj.archived = true;
        return Object.keys(obj).length > 0 ? JSON.stringify(obj) : "";
    }

    function calSlotMatchesDate(item, slot, dateKey) {
        if (!item || !slot) return false;
        const days = root.calToList(slot.days);
        if (days.length === 0) return false;
        const dow = root.calParseDateKey(dateKey).getDay();
        if (days.indexOf(dow) === -1) return false;
        const meta = root.calSlotMeta(item, slot);
        if (meta.from && dateKey < meta.from) return false;
        if (meta.until && dateKey > meta.until) return false;
        if (meta.archived && dateKey >= root.calTodayKey) return false;
        if (meta.skip.length > 0 && meta.skip.indexOf(dateKey) !== -1) return false;
        return true;
    }

    function calRepeatItemUntil(item) {
        if (!item) return "";
        const slots = root.calToList(item.slots);
        const slot = slots.length > 0 ? slots[0] : null;
        return root.calSlotMeta(item, slot).until;
    }

    function calRepeatItemStart(item) {
        if (!item) return "";
        const slots = root.calToList(item.slots);
        const slot = slots.length > 0 ? slots[0] : null;
        return root.calSlotMeta(item, slot).from;
    }

    function calRepeatSummary(item) {
        if (!item) return "";
        const slots = root.calToList(item.slots);
        if (slots.length === 0) return "";
        const dayOrder = [1, 2, 3, 4, 5, 6, 0];
        const dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
        const slot = slots[0];
        const days = root.calToList(slot.days).map(Number);
        const picked = [];
        for (let i = 0; i < dayOrder.length; i++) {
            if (days.indexOf(dayOrder[i]) !== -1) picked.push(dayNames[dayOrder[i]]);
        }
        const dayTxt = picked.length === 7 ? "Every day" : picked.join(", ");
        const tm = root.calFormatTimeSpan(slot.start, slot.end);
        const until = root.calRepeatItemUntil(item);
        let out = dayTxt + (tm ? (" · " + tm) : "");
        if (until) out += " · until " + until;
        return out;
    }

    readonly property var calActiveRepeats: {
        const list = root.calToList(NovaDaemon.calendarItems);
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            const slots = it ? root.calToList(it.slots) : [];
            if (slots.length === 0) continue;
            const meta = root.calSlotMeta(it, slots[0]);
            if (!meta.archived && (!meta.until || meta.until >= root.calTodayKey)) out.push(it);
        }
        return out;
    }

    readonly property var calEndedRepeats: {
        const list = root.calToList(NovaDaemon.calendarItems);
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            const slots = it ? root.calToList(it.slots) : [];
            if (slots.length === 0) continue;
            const meta = root.calSlotMeta(it, slots[0]);
            if (meta.archived || (meta.until && meta.until < root.calTodayKey)) out.push(it);
        }
        return out;
    }

    readonly property var calSpecialItems: {
        const list = root.calToList(NovaDaemon.calendarItems);
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            if (!it || String(it.tag || "") !== "special") continue;
            const d = String(it.date || "").trim();
            if (!/^\d{4}-\d{2}-\d{2}$/.test(d)) continue;
            out.push(it);
        }
        out.sort((a, b) => String(a.date || "").slice(5).localeCompare(String(b.date || "").slice(5)));
        return out;
    }

    function calParseSpecialTitle(raw) {
        const s = String(raw || "").trim();
        const idx = s.indexOf("|");
        if (idx === -1) return { emote: "", title: s || "Special date" };
        const left = s.slice(0, idx).trim();
        const right = s.slice(idx + 1).trim();
        return {
            emote: left,
            title: right || left || "Special date"
        };
    }

    function calParseSpecialDateInput(raw) {
        const s = String(raw || "").trim();
        let m = s.match(/^(\d{4})-(\d{2})-(\d{2})$/);
        let mm, dd, yy = "";
        if (m) {
            yy = m[1];
            mm = Number(m[2]);
            dd = Number(m[3]);
        } else {
            m = s.match(/^(\d{1,2})[-/](\d{1,2})$/);
            if (!m) return null;
            dd = Number(m[1]);
            mm = Number(m[2]);
        }
        if (mm < 1 || mm > 12 || dd < 1 || dd > 31) return null;
        // Validate calendar day using leap year 2000 so 29-02 stays allowed
        const test = new Date(2000, mm - 1, dd);
        if (test.getMonth() !== mm - 1 || test.getDate() !== dd) return null;
        return {
            mmdd: root.calPad2(mm) + "-" + root.calPad2(dd),
            year: yy
        };
    }

    function calSpecialSummary(itemObj) {
        if (!itemObj) return "Yearly";
        const d = String(itemObj.date || "").trim();
        const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        let label = "Yearly";
        if (/^\d{4}-\d{2}-\d{2}$/.test(d)) {
            const mm = Number(d.slice(5, 7));
            const dd = Number(d.slice(8, 10));
            label = (months[mm - 1] || "") + " " + dd;
        }
        const yr = String(itemObj.note || "").trim();
        return /^\d{4}$/.test(yr) ? (label + " · since " + yr) : (label + " · yearly");
    }

    function calSpecialsForDate(dateKey) {
        const k = String(dateKey || "");
        if (!/^\d{4}-\d{2}-\d{2}$/.test(k)) return [];
        const targetYear = Number(k.slice(0, 4));
        const targetMmdd = k.slice(5);
        const list = root.calSpecialItems;
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            const d = String(it.date || "").trim();
            if (d.slice(5) !== targetMmdd) continue;
            const noteYr = String(it.note || "").trim();
            let yearsLabel = "";
            if (/^\d{4}$/.test(noteYr)) {
                const diff = targetYear - Number(noteYr);
                if (diff > 0) yearsLabel = diff + "y";
            }
            const parsedTitle = root.calParseSpecialTitle(it.title);
            out.push({
                item: it,
                emote: parsedTitle.emote,
                title: parsedTitle.title,
                color: String(it.color || "#cba6f7"),
                yearsLabel: yearsLabel
            });
        }
        return out;
    }

    readonly property var calSelectedSpecials: root.calSpecialsForDate(root.calSelectedDateKey)

    function openSpecialEditor(itemObj) {
        root.calViewMode = "repeat";
        root.calRepTab = "special";
        root.calRepEditing = false;
        root.calSpecError = "";
        root.calSpecEditing = true;
        if (itemObj) {
            root.calSpecEditId = String(itemObj.id || "");
            root.calSpecEditObj = itemObj;
            root.calSpecColor = String(itemObj.color || "#cba6f7");
            calSpecTitleInput.text = String(itemObj.title || "");
            const dStr = String(itemObj.date || "");
            calSpecDateInput.text = /^\d{4}-\d{2}-\d{2}$/.test(dStr) ? (dStr.slice(8, 10) + "-" + dStr.slice(5, 7)) : "";
            calSpecYearInput.text = String(itemObj.note || "").trim();
        } else {
            root.calSpecEditId = "";
            root.calSpecEditObj = null;
            root.calSpecColor = "#cba6f7";
            calSpecTitleInput.text = "";
            const selStr = String(root.calSelectedDateKey || "");
            calSpecDateInput.text = /^\d{4}-\d{2}-\d{2}$/.test(selStr) ? (selStr.slice(8, 10) + "-" + selStr.slice(5, 7)) : "";
            calSpecYearInput.text = "";
        }
        IslandState.navZone = "content";
        Qt.callLater(() => calSpecTitleInput.forceActiveFocus());
    }

    function closeSpecialEditor() {
        root.calSpecEditing = false;
        root.calSpecEditId = "";
        root.calSpecEditObj = null;
        root.calSpecError = "";
        Qt.callLater(root.ensureCalNavFocus);
    }

    function saveSpecialItem() {
        const title = String(calSpecTitleInput.text || "").trim();
        if (!title) {
            root.calSpecError = "Enter a name";
            return false;
        }
        const parsed = root.calParseSpecialDateInput(calSpecDateInput.text);
        if (!parsed) {
            root.calSpecError = "Date: DD-MM (e.g. 08-01)";
            return false;
        }
        let yr = String(calSpecYearInput.text || "").trim();
        if (!yr && parsed.year) yr = parsed.year;
        if (yr && !/^\d{4}$/.test(yr)) {
            root.calSpecError = "Year: 4 digits (optional)";
            return false;
        }
        const orig = root.calSpecEditObj;
        const item = {
            id: root.calSpecEditId || ("spec-" + Date.now() + "-" + Math.floor(Math.random() * 1000)),
            title: title,
            color: root.calSpecColor || "#cba6f7",
            gcal: false,
            date: "2000-" + parsed.mmdd,
            start: "",
            end: "",
            note: yr,
            tag: "special",
            slots: [],
            doneDates: orig && orig.doneDates ? orig.doneDates : ({})
        };
        NovaDaemon.upsertCalendarItem(item);
        root.closeSpecialEditor();
        return true;
    }

    function toggleRepDay(dow) {
        const next = root.calRepDays.slice();
        const idx = next.indexOf(dow);
        if (idx === -1) next.push(dow);
        else next.splice(idx, 1);
        root.calRepDays = next;
        root.calRepError = "";
    }

    function openRepeatEditor(itemObj) {
        root.calViewMode = "repeat";
        root.calRepError = "";
        root.calRepEditing = true;
        if (itemObj) {
            const slots = root.calToList(itemObj.slots);
            const slot = slots.length > 0 ? slots[0] : {};
            root.calRepEditId = String(itemObj.id || "");
            root.calRepEditObj = itemObj;
            root.calRepDays = root.calToList(slot.days).map(Number);
            root.calRepColor = itemObj.color || "#89b4fa";
            calRepTitleInput.text = String(itemObj.title || "");
            calRepNoteInput.text = String(itemObj.note || "");
            calRepStartInput.text = String(slot.start || "");
            calRepEndInput.text = String(slot.end || "");
            calRepFromInput.text = root.calRepeatItemStart(itemObj);
            calRepUntilInput.text = root.calRepeatItemUntil(itemObj);
        } else {
            root.calRepEditId = "";
            root.calRepEditObj = null;
            root.calRepDays = [root.calParseDateKey(root.calSelectedDateKey).getDay()];
            root.calRepColor = root.calPickedColor || "#89b4fa";
            calRepTitleInput.text = "";
            calRepNoteInput.text = "";
            calRepStartInput.text = "";
            calRepEndInput.text = "";
            calRepFromInput.text = root.calTodayKey;
            calRepUntilInput.text = "";
        }
        IslandState.navZone = "content";
        Qt.callLater(() => calRepTitleInput.forceActiveFocus());
    }

    function closeRepeatEditor() {
        root.calRepEditing = false;
        root.calRepEditId = "";
        root.calRepEditObj = null;
        root.calRepError = "";
        if (IslandState.navZone === "content") IslandState.navZone = "main";
    }

    function saveRepeatItem() {
        const title = String(calRepTitleInput.text || "").trim();
        if (!title) {
            root.calRepError = "Enter an event title";
            return false;
        }
        if (!root.calRepDays || root.calRepDays.length === 0) {
            root.calRepError = "Pick at least one weekday";
            return false;
        }
        const st = root.calNormalizeTimeToken(calRepStartInput.text);
        if (!st) {
            root.calRepError = "Invalid start time (e.g. 1300)";
            return false;
        }
        const rawEnd = String(calRepEndInput.text || "").trim();
        const en = rawEnd ? root.calNormalizeTimeToken(rawEnd) : "";
        if (rawEnd && !en) {
            root.calRepError = "Invalid end time (e.g. 1630)";
            return false;
        }
        if (en && root.calTimeSortMinutes(en) <= root.calTimeSortMinutes(st)) {
            root.calRepError = "End time must be after start time";
            return false;
        }
        const rawFrom = String(calRepFromInput.text || "").trim();
        if (rawFrom && !root.calIsValidDateKey(rawFrom)) {
            root.calRepError = "From date: YYYY-MM-DD";
            return false;
        }
        const rawUntil = String(calRepUntilInput.text || "").trim();
        if (rawUntil && !root.calIsValidDateKey(rawUntil)) {
            root.calRepError = "Until date: YYYY-MM-DD";
            return false;
        }
        if (rawFrom && rawUntil && rawUntil < rawFrom) {
            root.calRepError = "Until must be after From date";
            return false;
        }

        const uniqDays = root.calRepDays.slice().sort((a, b) => a - b);
        const orig = root.calRepEditObj;
        const origSlots = orig ? root.calToList(orig.slots) : [];
        const origSlot = origSlots.length > 0 ? origSlots[0] : null;
        const origMeta = orig ? root.calSlotMeta(orig, origSlot) : { skip: [], archived: false };
        const keepArchived = origMeta.archived && (!rawUntil || rawUntil >= root.calTodayKey);
        const item = {
            id: root.calRepEditId || ("rep-" + Date.now() + "-" + Math.floor(Math.random() * 1000)),
            title: title,
            color: root.calRepColor || "#89b4fa",
            gcal: orig ? !!orig.gcal : false,
            date: null,
            start: "",
            end: "",
            note: String(calRepNoteInput.text || "").trim(),
            tag: orig ? (orig.tag || "") : "",
            slots: [{ days: uniqDays, start: st, end: en, note: root.calEncodeSlotMeta(rawFrom, rawUntil, origMeta.skip, keepArchived) }],
            doneDates: (orig && orig.doneDates) ? orig.doneDates : ({})
        };
        NovaDaemon.upsertCalendarItem(item);
        root.closeRepeatEditor();
        return true;
    }

    function archiveRepeatItem(itemObj) {
        if (!itemObj) return;
        const slots = root.calToList(itemObj.slots).map(s => {
            const m = root.calSlotMeta(itemObj, s);
            return Object.assign({}, s, { note: root.calEncodeSlotMeta(m.from, m.until, m.skip, true) });
        });
        NovaDaemon.upsertCalendarItem(Object.assign({}, itemObj, { slots: slots }));
    }

    function restoreRepeatItem(itemObj) {
        if (!itemObj) return;
        const slots = root.calToList(itemObj.slots).map(s => {
            const m = root.calSlotMeta(itemObj, s);
            const until = (m.until && m.until < root.calTodayKey) ? "" : m.until;
            return Object.assign({}, s, { note: root.calEncodeSlotMeta(m.from, until, m.skip, false) });
        });
        NovaDaemon.upsertCalendarItem(Object.assign({}, itemObj, { slots: slots }));
    }

    function calDotsForDate(items, dateKey) {
        const list = root.calToList(items);
        const dots = [];
        for (let i = 0; i < list.length && dots.length < 3; i++) {
            const item = list[i];
            if (!item) continue;
            // Only show one-time timed events as month dots (weekly classes & yearly special dates stay quiet)
            if (String(item.tag || "") === "special") continue;
            if (root.calToList(item.slots).length > 0) continue;
            if (item.date !== dateKey) continue;
            if (!String(item.start || "").trim()) continue;
            dots.push(item.color || "#89b4fa");
        }
        return dots;
    }

    property var calHolidayCache: ({})
    property string _calHolidayBuf: ""

    Process {
        id: thHolidaysProc
        command: ["python3", "/home/ongkung/.config/quickshell/nova/scripts/sync-th-holidays.py"]
        running: true
        stdout: SplitParser {
            onRead: data => {
                if (data) root._calHolidayBuf += String(data);
            }
        }
        onExited: (code, status) => {
            const raw = (root._calHolidayBuf || "").trim();
            root._calHolidayBuf = "";
            if (!raw) return;
            try {
                const parsed = JSON.parse(raw);
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                    root.calHolidayCache = parsed;
                }
            } catch (e) {}
        }
    }

    function calGetHoliday(dateKey) {
        const k = String(dateKey || "");
        if (root.calHolidayCache && root.calHolidayCache[k]) return root.calHolidayCache[k];
        return ThaiHolidays.getHoliday(k);
    }

    readonly property var calSelectedHoliday: root.calGetHoliday(root.calSelectedDateKey)

    function calOccurrencesForDate(items, dateKey) {
        const list = root.calToList(items);
        const schedule = [];
        const todos = [];
        for (let i = 0; i < list.length; i++) {
            const item = list[i];
            if (!item) continue;
            if (String(item.tag || "") === "special") continue;
            const doneDates = item.doneDates || ({});
            const slots = root.calToList(item.slots);
            if (slots.length > 0) {
                for (let s = 0; s < slots.length; s++) {
                    const slot = slots[s];
                    if (root.calSlotMatchesDate(item, slot, dateKey)) {
                        const dk = dateKey + ":" + s;
                        schedule.push({
                            item: item,
                            isRep: true,
                            doneKey: dk,
                            done: !!doneDates[dk],
                            start: String(slot.start || "").trim(),
                            end: String(slot.end || "").trim(),
                            timeLabel: calFormatTimeSpan(slot.start, slot.end)
                        });
                    }
                }
            } else if (item.date === dateKey) {
                const st = String(item.start || "").trim();
                const en = String(item.end || "").trim();
                const entry = {
                    item: item,
                    isRep: false,
                    doneKey: dateKey,
                    done: !!doneDates[dateKey],
                    start: st,
                    end: en,
                    timeLabel: calFormatTimeSpan(st, en)
                };
                if (st.length > 0) schedule.push(entry);
                else todos.push(entry);
            }
        }
        schedule.sort((a, b) => calTimeSortMinutes(a.start) - calTimeSortMinutes(b.start));
        return { schedule: schedule, todos: todos };
    }

    function calBuildWeekCells(selectedKey) {
        const dt = root.calParseDateKey(selectedKey);
        const dow = dt.getDay();
        const mondayOffset = (dow + 6) % 7;
        const start = new Date(dt.getFullYear(), dt.getMonth(), dt.getDate() - mondayOffset);
        const cells = [];
        for (let i = 0; i < 7; i++) {
            const cur = new Date(start.getFullYear(), start.getMonth(), start.getDate() + i);
            cells.push({
                day: cur.getDate(),
                dayName: root.calWeekdays[i],
                key: root.calFormatDateKey(cur.getFullYear(), cur.getMonth(), cur.getDate()),
                muted: cur.getMonth() !== dt.getMonth()
            });
        }
        return cells;
    }

    function calNormalizeTimeToken(tok) {
        const s = String(tok || "").trim();
        let h = -1;
        let m = -1;
        let mc = s.match(/^(\d{1,2}):(\d{2})$/);
        if (mc) {
            h = parseInt(mc[1], 10);
            m = parseInt(mc[2], 10);
        } else {
            let md = s.match(/^(\d{3,4})$/);
            if (md) {
                const digits = md[1];
                h = parseInt(digits.slice(0, digits.length - 2), 10);
                m = parseInt(digits.slice(-2), 10);
            }
        }
        if (isNaN(h) || isNaN(m) || h < 0 || h > 23 || m < 0 || m > 59) return "";
        return root.calPad2(h) + ":" + root.calPad2(m);
    }

    function parseQuickTaskText(rawText) {
        const raw = String(rawText || "").trim();
        if (!raw) return null;
        const T = "(?:\\d{1,2}:\\d{2}|\\d{3,4})";
        const tryPair = (a, b, ttl) => {
            const st = root.calNormalizeTimeToken(a);
            const en = root.calNormalizeTimeToken(b);
            const cleanT = String(ttl || "").trim();
            if (st && en && cleanT) return { title: cleanT, start: st, end: en };
            return null;
        };
        const trySingle = (a, ttl) => {
            const st = root.calNormalizeTimeToken(a);
            const cleanT = String(ttl || "").trim();
            if (st && cleanT) return { title: cleanT, start: st, end: "" };
            return null;
        };

        // 1. Start-end range at beginning: "1300 1630 event", "1300-1630 event", "13:00-16:30 event"
        let m = raw.match(new RegExp("^(" + T + ")(?:\\s*[-–—]\\s*|\\s+)(" + T + ")\\s+(.+)$"));
        if (m) {
            const r = tryPair(m[1], m[2], m[3]);
            if (r) return r;
        }
        // 2. Start-end range at end: "event 1300 1630", "event 1300-1630", "event 13:00-16:30"
        m = raw.match(new RegExp("^(.+?)\\s+(" + T + ")(?:\\s*[-–—]\\s*|\\s+)(" + T + ")$"));
        if (m) {
            const r = tryPair(m[2], m[3], m[1]);
            if (r) return r;
        }
        // 3. Single time at beginning: "1300 event", "13:00 event", "930 quiz"
        m = raw.match(new RegExp("^(" + T + ")\\s+(.+)$"));
        if (m) {
            const r = trySingle(m[1], m[2]);
            if (r) return r;
        }
        // 4. Single time at end: "event 1300", "event 13:00"
        m = raw.match(new RegExp("^(.+?)\\s+(" + T + ")$"));
        if (m) {
            const r = trySingle(m[2], m[1]);
            if (r) return r;
        }
        return null;
    }

    function _validateParsedEvent(parsed) {
        if (!parsed) {
            root.calInputError = "Include time · e.g. 1300 1630 lecture";
            calInputErrTimer.restart();
            return false;
        }
        if (parsed.end && parsed.end.length > 0) {
            const stMin = root.calTimeSortMinutes(parsed.start);
            const enMin = root.calTimeSortMinutes(parsed.end);
            if (enMin <= stMin) {
                root.calInputError = "End time must be after start time";
                calInputErrTimer.restart();
                return false;
            }
        }
        root.calInputError = "";
        calInputErrTimer.stop();
        return true;
    }

    function addQuickTask(rawText) {
        const parsed = root.parseQuickTaskText(rawText);
        if (!root._validateParsedEvent(parsed)) return false;
        const item = {
            id: "cal-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
            title: parsed.title,
            color: root.calPickedColor || "#89b4fa",
            gcal: false,
            date: root.calSelectedDateKey,
            start: parsed.start,
            end: parsed.end,
            note: "",
            tag: "",
            slots: [],
            doneDates: ({})
        };
        root.calColorPickerOpen = false;
        NovaDaemon.upsertCalendarItem(item);
        return true;
    }

    function saveEditedCalendarItem(origItem, rawText) {
        if (!origItem) return false;
        const parsed = root.parseQuickTaskText(rawText);
        if (!root._validateParsedEvent(parsed)) return false;
        const updated = {
            id: origItem.id,
            title: parsed.title,
            color: root.calPickedColor || origItem.color || "#89b4fa",
            gcal: !!origItem.gcal,
            date: origItem.date || root.calSelectedDateKey,
            start: parsed.start,
            end: parsed.end,
            note: origItem.note || "",
            tag: origItem.tag || "",
            slots: origItem.slots || [],
            doneDates: origItem.doneDates || ({})
        };
        root.calEditingItemId = "";
        root.calEditingItemObj = null;
        root.calColorPickerOpen = false;
        if (IslandState.navZone === "content") IslandState.navZone = "main";
        NovaDaemon.upsertCalendarItem(updated);
        return true;
    }

    function startEditCalendarItem(itemObj) {
        if (!itemObj) return;
        root.calEditingItemId = String(itemObj.id || "");
        root.calEditingItemObj = itemObj;
        root.calPickedColor = itemObj.color || "#89b4fa";
        root.calColorPickerOpen = false;
        quickAddInput.text = root.formatItemForEdit(itemObj);
        IslandState.navZone = "content";
        Qt.callLater(() => {
            quickAddInput.forceActiveFocus();
            quickAddInput.selectAll();
        });
    }

    function cancelEditCalendarItem() {
        root.calEditingItemId = "";
        root.calEditingItemObj = null;
        root.calColorPickerOpen = false;
        root.calInputError = "";
        calInputErrTimer.stop();
        quickAddInput.text = "";
        if (IslandState.navZone === "content") IslandState.navZone = "main";
    }

    function cycleCalPickedColor(delta) {
        const list = root.calColorChoices;
        let idx = list.indexOf(root.calPickedColor);
        if (idx < 0) idx = 0;
        const next = (idx + delta + list.length) % list.length;
        root.calPickedColor = list[next];
    }

    function formatItemForEdit(item) {
        if (!item) return "";
        const st = String(item.start || "").trim();
        const en = String(item.end || "").trim();
        const ttl = String(item.title || "").trim();
        if (st && en) return st + "-" + en + " " + ttl;
        if (st) return st + " " + ttl;
        return ttl;
    }

    function startFocusForTask() {
        if (!NovaDaemon.focusRunning && NovaDaemon.focusMode !== "focus") {
            NovaDaemon.setFocusMode("focus");
        }
        if (!NovaDaemon.focusRunning) {
            NovaDaemon.toggleFocus();
        }
        IslandState.switchTab("focus");
    }

    function calBuildMonthRows(cells) {
        const rows = [];
        for (let r = 0; r < 6; r++) {
            rows.push(cells.slice(r * 7, r * 7 + 7));
        }
        return rows;
    }

    function calFindWeekIndex(rows, dateKey) {
        for (let r = 0; r < rows.length; r++) {
            const row = rows[r];
            for (let c = 0; c < row.length; c++) {
                if (row[c] && row[c].key === dateKey) return r;
            }
        }
        return 0;
    }

    function calGroupScheduleByTime(schedule) {
        const list = Array.isArray(schedule) ? schedule : [];
        const groups = [];
        const byKey = ({});
        for (let i = 0; i < list.length; i++) {
            const entry = list[i];
            const key = String(entry.timeLabel || entry.start || "");
            if (!byKey[key]) {
                const g = {
                    timeLabel: key,
                    hasEnd: String(entry.end || "").length > 0,
                    color: (entry.item && entry.item.color) ? entry.item.color : "#89b4fa",
                    entries: []
                };
                byKey[key] = g;
                groups.push(g);
            }
            byKey[key].entries.push(entry);
        }
        return groups;
    }

    function calSplitTimeline(schedule) {
        const list = (schedule && schedule.length > 0) ? schedule : [];
        const ranges = [];
        const flagGroups = [];
        const flagByKey = ({});
        for (let i = 0; i < list.length; i++) {
            const entry = list[i];
            if (!entry) continue;
            const stMin = root.calTimeSortMinutes(entry.start);
            if (stMin >= 24 * 60) continue;
            const enStr = String(entry.end || "").trim();
            const enMin = enStr.length > 0 ? root.calTimeSortMinutes(enStr) : -1;
            if (enMin > stMin && enMin <= 24 * 60) {
                ranges.push({
                    entry: entry,
                    startMin: stMin,
                    endMin: enMin,
                    color: (entry.item && entry.item.color) ? entry.item.color : "#89b4fa"
                });
            } else {
                const key = String(entry.start || entry.timeLabel || "");
                if (!flagByKey[key]) {
                    const g = {
                        timeLabel: key,
                        startMin: stMin,
                        color: (entry.item && entry.item.color) ? entry.item.color : "#f38ba8",
                        entries: []
                    };
                    flagByKey[key] = g;
                    flagGroups.push(g);
                }
                flagByKey[key].entries.push(entry);
            }
        }
        // Side-by-side column layout for overlapping range blocks (Google Calendar style)
        ranges.sort((a, b) => (a.startMin !== b.startMin) ? (a.startMin - b.startMin) : (b.endMin - a.endMin));
        const active = [];
        for (let i = 0; i < ranges.length; i++) {
            const ev = ranges[i];
            for (let j = active.length - 1; j >= 0; j--) {
                if (active[j].endMin <= ev.startMin) active.splice(j, 1);
            }
            const used = ({});
            for (let j = 0; j < active.length; j++) used[active[j].col] = true;
            let col = 0;
            while (used[col]) col++;
            ev.col = col;
            ev.cols = 1;
            active.push(ev);

            // Propagate cluster width to all currently overlapping blocks
            let maxCol = 0;
            for (let j = 0; j < active.length; j++) {
                if (active[j].col > maxCol) maxCol = active[j].col;
            }
            for (let j = 0; j < active.length; j++) {
                if (active[j].cols < maxCol + 1) active[j].cols = maxCol + 1;
            }

            // Detect if a single-time event sits right on top of this block's start edge
            ev.hasStartFlag = false;
            for (let k = 0; k < flagGroups.length; k++) {
                const diff = flagGroups[k].startMin - ev.startMin;
                if (diff >= -5 && diff <= 20) {
                    ev.hasStartFlag = true;
                    break;
                }
            }
        }
        // Mark single-time events that sit inside a range block so they indent cleanly like nested cards
        for (let k = 0; k < flagGroups.length; k++) {
            const fg = flagGroups[k];
            fg.inRange = false;
            fg.rangeColor = "";
            for (let i = 0; i < ranges.length; i++) {
                if (fg.startMin >= ranges[i].startMin && fg.startMin <= ranges[i].endMin) {
                    fg.inRange = true;
                    fg.rangeColor = String(ranges[i].color || "");
                    break;
                }
            }
        }
        return { ranges: ranges, flags: flagGroups };
    }

    function calTimelineY(minutes) {
        const startMin = root.calTimelineStartHour * 60;
        const clamped = Math.max(startMin, Math.min(root.calTimelineEndMinutes, minutes));
        return ((clamped - startMin) / 60.0) * root.calHourHeight;
    }

    function calFormatNowLabel(totalMin) {
        const h = Math.floor(totalMin / 60) % 24;
        const m = totalMin % 60;
        return root.calPad2(h) + ":" + root.calPad2(m);
    }

    function calScrollTimelineSmart() {
        const viewH = calTimelineFlick.height;
        const maxY = Math.max(0, calTimelineFlick.contentHeight - viewH);
        let targetMin = -1;
        if (root.calSelectedDateKey === root.calTodayKey) {
            targetMin = root.calNowMinutes - 75;
        } else if (root.calDayData.schedule && root.calDayData.schedule.length > 0) {
            const firstMin = root.calTimeSortMinutes(root.calDayData.schedule[0].start);
            if (firstMin < 24 * 60) targetMin = firstMin - 30;
        } else {
            targetMin = 8 * 60;
        }
        const y = targetMin >= 0 ? root.calTimelineY(targetMin) : 0;
        calTimelineFlick.contentY = Math.max(0, Math.min(maxY, y));
    }

    Timer {
        id: calNowTimer
        interval: 30000
        repeat: true
        running: IslandState.open && IslandState.activeTab === "system"
        onTriggered: {
            const d = new Date();
            root.calNowMinutes = d.getHours() * 60 + d.getMinutes();
        }
    }

    readonly property var calMonthCells: calBuildMonthCells(calYear, calMonth)
    readonly property var calMonthRows: calBuildMonthRows(calMonthCells)
    readonly property int calSelectedWeekIndex: calFindWeekIndex(calMonthRows, calSelectedDateKey)
    readonly property var calWeekCells: calBuildWeekCells(calSelectedDateKey)
    readonly property var calDayData: calOccurrencesForDate(NovaDaemon.calendarItems, calSelectedDateKey)
    readonly property var calTimelineData: calSplitTimeline(calDayData.schedule)
    readonly property var calTimelineHours: {
        const marks = [];
        for (let h = calTimelineStartHour; h < calTimelineEndHour; h++) marks.push(h * 60);
        marks.push(calTimelineEndMinutes);
        return marks;
    }
    onCalSelectedDateKeyChanged: {
        root.calExpandedFlagTime = "";
        Qt.callLater(root.calScrollTimelineSmart);
    }
    readonly property bool calShowingOtherMonth: {
        const now = new Date();
        return calYear !== now.getFullYear() || calMonth !== now.getMonth();
    }
    readonly property bool calShowingOtherDate: calViewMode === "today"
        ? (calSelectedDateKey !== calTodayKey)
        : calShowingOtherMonth
    readonly property string calHeaderMonthYear: {
        if (calViewMode === "today") {
            const dt = calParseDateKey(calSelectedDateKey);
            return calFullMonths[dt.getMonth()] + " " + dt.getFullYear();
        }
        return calFullMonths[calMonth] + " " + calYear;
    }
    readonly property string calQuickAddPlaceholder: {
        if (calSelectedDateKey === calTodayKey) return "Add: 1300 1630 lecture";
        const dt = calParseDateKey(calSelectedDateKey);
        return "Add " + calShortDays[dt.getDay()] + " " + dt.getDate() + ": 1300 1630 lecture";
    }

    function handleEscape() {
        if (root.calSpecEditing) {
            root.closeSpecialEditor();
            return true;
        }
        if (root.calRepEditing) {
            root.closeRepeatEditor();
            return true;
        }
        if (root.calViewMode === "repeat") {
            root.calViewMode = "today";
            return true;
        }
        if (root.calColorPickerOpen) {
            root.calColorPickerOpen = false;
            return true;
        }
        if (root.calExpandedFlagTime !== "") {
            root.calExpandedFlagTime = "";
            return true;
        }
        if (root.calEditingItemId !== "") {
            root.cancelEditCalendarItem();
            return true;
        }
        if (root.showQuickAddTask) {
            root.showQuickAddTask = false;
            if (IslandState.navZone === "content") IslandState.navZone = "main";
            return true;
        }
        if (rightPanel.handleEscape()) return true;
        if (root._calHoverFocused) {
            root._calHoverFocused = false;
            if (IslandState.navZone === "content") IslandState.navZone = "main";
            return true;
        }
        return false;
    }

    function refreshNow() {
        SystemState.refreshBrightness();
        SystemState.refreshNightLight();
        SystemState.refreshChargeLimit();
        SystemState.refreshAutoRotate();
        SystemState.refreshAudioSinks();
        SystemState.refreshDisplays();
        NovaDaemon.refreshCalendar();
        TaskMonitor.ensureRunning();
        root.showQuickAddTask = false;
        root.calExpandedFlagTime = "";
        root.cancelEditCalendarItem();
        root.calResetToday();
        const nowD = new Date();
        root.calNowMinutes = nowD.getHours() * 60 + nowD.getMinutes();
        Qt.callLater(root.calScrollTimelineSmart);
    }

    Component.onCompleted: {
        refreshNow();
        rightPanel.resetPanel();
    }

    function ensureCalNavFocus() {
        if (!IslandState.open || IslandState.activeTab !== "system") return;
        if (!calCardHover.hovered) return;
        if (root.calViewMode === "repeat" || root.calRepEditing || root.calSpecEditing) return;
        if (quickAddInput.activeFocus || rightPanel.passwordInputFocused || root.calEditingItemId !== "") return;
        root._calHoverFocused = true;
        IslandState.navZone = "content";
        calNavHost.forceActiveFocus();
        Qt.callLater(() => {
            if (IslandState.open && IslandState.activeTab === "system" && calCardHover.hovered
                && root.calViewMode !== "repeat" && !root.calRepEditing && !root.calSpecEditing
                && !quickAddInput.activeFocus && !rightPanel.passwordInputFocused && root.calEditingItemId === "") {
                calNavHost.forceActiveFocus();
            }
        });
    }

    onCalViewModeChanged: {
        root._calModeTransitioning = true;
        calModeTransTimer.restart();
        if (calViewMode !== "repeat") Qt.callLater(root.ensureCalNavFocus);
    }

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "system") {
                root.refreshNow();
                Qt.callLater(root.ensureCalNavFocus);
                mediaCard.snapLyricsToCurrent();
            }
            rightPanel.resetPanel();
        }
        function onActiveTabChanged() {
            if (IslandState.activeTab !== "system") {
                rightPanel.resetPanel();
            } else if (IslandState.open) {
                mediaCard.snapLyricsToCurrent();
            }
        }
        function onOpenChanged() {
            if (IslandState.open) {
                if (IslandState.activeTab === "system") {
                    mediaCard.snapLyricsToCurrent();
                }
            } else {
                root._calHoverFocused = false;
                rightPanel.resetPanel();
            }
        }
    }

    // Modular Bento Workspace (988x370 — balanced 316 | 316 | 316)
    RowLayout {
        anchors.fill: parent
        anchors.topMargin: 10
        anchors.bottomMargin: 12
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 8

        // ---- COLUMN 1 (316px): Today/Week Agenda <-> Full Month Calendar ----
        Rectangle {
            id: calendarCard
            Layout.minimumWidth: 316
            Layout.preferredWidth: 316
            Layout.maximumWidth: 316
            Layout.fillHeight: true
            radius: 13
            color: Theme.surfaceCard
            clip: true

            // Auto-focus calendar keyboard navigation while hovering (yields to text inputs & repeat view)
            HoverHandler {
                id: calCardHover
                onHoveredChanged: {
                    if (hovered) {
                        root.ensureCalNavFocus();
                    } else if (root._calHoverFocused) {
                        root._calHoverFocused = false;
                        if (!root.calRepEditing && !root.calSpecEditing && !quickAddInput.activeFocus && !rightPanel.passwordInputFocused && root.calEditingItemId === "" && IslandState.navZone === "content") {
                            IslandState.navZone = "main";
                        }
                    }
                }
            }

            // Keyboard arrow handler: Week = Left/Right only; Month = full 4-way movement
            Item {
                id: calNavHost
                focus: false
                Keys.onPressed: event => {
                    if (root.calViewMode === "repeat" || root.calRepEditing || root.calSpecEditing || quickAddInput.activeFocus || rightPanel.passwordInputFocused) return;

                    if (event.modifiers & Qt.AltModifier) {
                        const tabMap = {};
                        tabMap[Qt.Key_1] = "search";
                        tabMap[Qt.Key_2] = "agents";
                        tabMap[Qt.Key_3] = "chat";
                        tabMap[Qt.Key_4] = "system";
                        tabMap[Qt.Key_5] = "apps";
                        tabMap[Qt.Key_6] = "focus";
                        tabMap[Qt.Key_7] = "clip";
                        if (tabMap[event.key]) {
                            event.accepted = true;
                            root._calHoverFocused = false;
                            IslandState.navZone = "main";
                            IslandState.switchTab(tabMap[event.key]);
                            return;
                        }
                        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                            event.accepted = true;
                            root._calHoverFocused = false;
                            IslandState.navZone = "main";
                            IslandState.stepMainTab(event.key === Qt.Key_Left ? -1 : 1);
                            return;
                        }
                    }

                    if (event.key === Qt.Key_Left) {
                        event.accepted = true;
                        root.calStepDay(-1);
                    } else if (event.key === Qt.Key_Right) {
                        event.accepted = true;
                        root.calStepDay(1);
                    } else if (event.key === Qt.Key_Up) {
                        event.accepted = true;
                        if (root.calViewMode === "month") root.calStepDay(-7);
                    } else if (event.key === Qt.Key_Down) {
                        event.accepted = true;
                        if (root.calViewMode === "month") root.calStepDay(7);
                    } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && root.calViewMode === "month") {
                        event.accepted = true;
                        root.calViewMode = "today";
                    } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                        event.accepted = true;
                        root.calViewMode = root.calViewMode === "today" ? "month" : "today";
                    } else if (event.key === Qt.Key_Escape) {
                        event.accepted = true;
                        root._calHoverFocused = false;
                        if (IslandState.navZone === "content") IslandState.navZone = "main";
                    }
                }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 8

                // Calendar Header: Month Year ⌄ (toggles Month view) · Today? · EN/TH · ‹ ›
                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumHeight: 24
                    Layout.preferredHeight: 24
                    Layout.maximumHeight: 24
                    spacing: 4

                    Rectangle {
                        Layout.leftMargin: -5
                        Layout.preferredWidth: calMonthToggleRow.implicitWidth + 10
                        implicitWidth: calMonthToggleRow.implicitWidth + 10
                        implicitHeight: 24
                        radius: 6
                        color: calTitleMouse.containsMouse ? "#1affffff" : "transparent"

                        Row {
                            id: calMonthToggleRow
                            anchors.left: parent.left
                            anchors.leftMargin: 5
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.calViewMode === "repeat"
                                    ? (root.calRepTab === "special" ? "Special" : "Repeating")
                                    : root.calHeaderMonthYear
                                color: calTitleMouse.containsMouse ? Theme.accent : Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.Bold
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.calViewMode === "month" ? "󰅃" : (root.calViewMode === "repeat" ? "󰅁" : "󰅀")
                                color: calTitleMouse.containsMouse ? Theme.accent : Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                        }

                        MouseArea {
                            id: calTitleMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.calViewMode === "repeat") {
                                    root.closeRepeatEditor();
                                    root.closeSpecialEditor();
                                    root.calViewMode = "today";
                                } else {
                                    root.calViewMode = root.calViewMode === "today" ? "month" : "today";
                                }
                                Qt.callLater(root.ensureCalNavFocus);
                            }
                        }
                    }

                    Rectangle {
                        visible: root.calShowingOtherDate && root.calViewMode !== "repeat"
                        implicitWidth: calTodayTxt.implicitWidth + 10
                        implicitHeight: 18
                        radius: 5
                        color: calTodayMouse.containsMouse ? "#3c89b4fa" : "#2689b4fa"

                        Text {
                            id: calTodayTxt
                            anchors.centerIn: parent
                            text: "Today"
                            color: "#89b4fa"
                            font.family: Theme.fontUI
                            font.pixelSize: 8
                            font.weight: Font.Bold
                        }

                        MouseArea {
                            id: calTodayMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.calResetToday()
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Compact clickable EN/TH layout pill
                    Rectangle {
                        implicitWidth: kbChipTxt.implicitWidth + 10
                        implicitHeight: 22
                        radius: 6
                        color: kbChipMouse.containsMouse ? "#28ffffff" : "#16ffffff"

                        Behavior on color { ColorAnimation { duration: 120 } }

                        Text {
                            id: kbChipTxt
                            anchors.centerIn: parent
                            text: SystemState.keyboardLayout
                            color: SystemState.keyboardLayout === "TH" ? Theme.accent : "#c6d0f5"
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Bold
                        }

                        MouseArea {
                            id: kbChipMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: SystemState.switchKeyboardLayout()
                        }
                    }

                    Rectangle {
                        visible: root.calViewMode !== "repeat"
                        width: 22
                        height: 22
                        radius: 6
                        color: calPrevMouse.containsMouse ? "#28ffffff" : "#14ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: "󰅁"
                            color: calPrevMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: calPrevMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.calViewMode === "today") root.calStepDay(-7);
                                else root.calStepMonth(-1);
                                Qt.callLater(root.ensureCalNavFocus);
                            }
                        }
                    }

                    Rectangle {
                        visible: root.calViewMode !== "repeat"
                        width: 22
                        height: 22
                        radius: 6
                        color: calNextMouse.containsMouse ? "#28ffffff" : "#14ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: "󰅂"
                            color: calNextMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: calNextMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.calViewMode === "today") root.calStepDay(7);
                                else root.calStepMonth(1);
                                Qt.callLater(root.ensureCalNavFocus);
                            }
                        }
                    }

                    // Compact Repeat view toggle button pinned at the far right edge
                    Rectangle {
                        width: 22
                        height: 22
                        radius: 6
                        color: root.calViewMode === "repeat"
                            ? "#3889b4fa"
                            : (calRepToggleMouse.containsMouse ? "#28ffffff" : "#14ffffff")

                        Behavior on color { ColorAnimation { duration: 120 } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰑖"
                            color: root.calViewMode === "repeat" ? Theme.accent : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }

                        MouseArea {
                            id: calRepToggleMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.calViewMode === "repeat") {
                                    root.closeRepeatEditor();
                                    root.closeSpecialEditor();
                                    root.calViewMode = "today";
                                } else {
                                    root.calViewMode = "repeat";
                                }
                            }
                        }
                    }
                }

                // Unified Stationary Weekday Header + Accordion 6-Row Month/Week Grid + Day Agenda
                ColumnLayout {
                    visible: root.calViewMode !== "repeat"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 4

                    // Stationary Weekday Header Row (Mon–Sun) — never moves between Week & Month views
                    Row {
                        id: sharedWeekdayRow
                        Layout.fillWidth: true
                        Layout.minimumHeight: 16
                        Layout.preferredHeight: 16
                        Layout.maximumHeight: 16

                        Repeater {
                            model: root.calWeekdays

                            delegate: Text {
                                required property var modelData
                                required property int index
                                readonly property int selDow: (root.calParseDateKey(root.calSelectedDateKey).getDay() + 6) % 7
                                width: sharedWeekdayRow.width / 7
                                height: sharedWeekdayRow.height
                                verticalAlignment: Text.AlignVCenter
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData
                                color: (root.calViewMode === "today" && index === selDow) ? Theme.textPrimary : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: (root.calViewMode === "today" && index === selDow) ? Font.DemiBold : Font.Medium
                            }
                        }
                    }

                    // Fixed body area below stationary Mon–Sun header (prevents ColumnLayout re-centering during Week <-> Month!)
                    Item {
                        id: calBodyClip
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true

                    // Always 6-row Month Grid pinned to the top: expands downward & collapses upward smoothly
                    Column {
                        id: calWeeksCol
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        spacing: 0

                        Repeater {
                            model: root.calMonthRows

                            delegate: Item {
                                id: weekRowSlot
                                required property var modelData
                                required property int index
                                readonly property bool isMonthMode: root.calViewMode === "month"
                                readonly property bool isSelectedWeek: index === root.calSelectedWeekIndex
                                readonly property bool rowVisible: isMonthMode || isSelectedWeek
                                readonly property real targetH: rowVisible ? (isMonthMode ? 45 : 40) : 0

                                width: calWeeksCol.width
                                height: targetH
                                opacity: rowVisible ? 1.0 : 0.0
                                visible: height > 0.5 || opacity > 0.01
                                enabled: rowVisible
                                clip: true

                                Behavior on height {
                                    enabled: root._calModeTransitioning
                                    NumberAnimation { duration: 220; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
                                }
                                Behavior on opacity {
                                    enabled: root._calModeTransitioning
                                    NumberAnimation { duration: weekRowSlot.rowVisible ? 180 : 110; easing.type: Easing.OutCubic }
                                }

                                Row {
                                    id: weekRowInner
                                    anchors.top: parent.top
                                    anchors.topMargin: weekRowSlot.isMonthMode ? 4 : 2
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: 36

                                    Repeater {
                                        model: weekRowSlot.modelData

                                        delegate: Item {
                                            id: dayCellWrap
                                            required property var modelData
                                            readonly property bool isToday: modelData.key === root.calTodayKey
                                            readonly property bool isSelected: modelData.key === root.calSelectedDateKey
                                            readonly property var holiday: root.calGetHoliday(modelData.key)
                                            readonly property bool isPublicHoliday: !!(holiday && holiday.isPublic)
                                            readonly property bool isObservance: !!(holiday && !holiday.isPublic)
                                            readonly property var specials: root.calSpecialsForDate(modelData.key)
                                            readonly property bool hasSpecial: specials.length > 0
                                            readonly property color specialColor: hasSpecial ? specials[0].color : "#cba6f7"
                                            readonly property string specialEmote: {
                                                for (let si = 0; si < specials.length; si++) {
                                                    if (specials[si].emote) return specials[si].emote;
                                                }
                                                return "";
                                            }
                                            readonly property var dots: root.calDotsForDate(NovaDaemon.calendarItems, modelData.key)

                                            width: weekRowInner.width / 7
                                            height: weekRowInner.height

                                            Rectangle {
                                                anchors.centerIn: parent
                                                width: 36
                                                height: 36
                                                radius: 10
                                                color: dayCellWrap.isSelected
                                                    ? "#28ffffff"
                                                    : (dayCellMouse.containsMouse ? "#1affffff" : "transparent")
                                                border.width: 0

                                                Behavior on color { ColorAnimation { duration: 110 } }

                                                // Top-right special emote badge (e.g. 🎂 / 💕)
                                                Text {
                                                    visible: dayCellWrap.specialEmote.length > 0
                                                    anchors.top: parent.top
                                                    anchors.right: parent.right
                                                    anchors.topMargin: -4
                                                    anchors.rightMargin: 2
                                                    text: dayCellWrap.specialEmote
                                                    opacity: dayCellWrap.modelData.muted ? 0.45 : 1.0
                                                    font.pixelSize: 12
                                                }

                                                // Fixed number height across every day; dots tuck underneath without shifting rows
                                                Text {
                                                    anchors.centerIn: parent
                                                    anchors.verticalCenterOffset: -2
                                                    text: String(dayCellWrap.modelData.day)
                                                    color: dayCellWrap.isSelected
                                                        ? Theme.textPrimary
                                                        : (dayCellWrap.isToday
                                                            ? "#b4d0fb"
                                                            : (dayCellWrap.modelData.muted
                                                                ? (dayCellWrap.isPublicHoliday
                                                                    ? "#58f38ba8"
                                                                    : (dayCellWrap.hasSpecial
                                                                        ? Qt.rgba(dayCellWrap.specialColor.r, dayCellWrap.specialColor.g, dayCellWrap.specialColor.b, 0.35)
                                                                        : (dayCellWrap.isObservance ? "#58f9e2af" : "#48cdd6f4")))
                                                                : (dayCellWrap.isPublicHoliday
                                                                    ? "#f3a0b2"
                                                                    : (dayCellWrap.hasSpecial
                                                                        ? dayCellWrap.specialColor
                                                                        : (dayCellWrap.isObservance ? "#f9e2af" : Theme.textPrimary)))))
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 12
                                                    font.weight: (dayCellWrap.isToday || dayCellWrap.isSelected) ? Font.Bold : Font.DemiBold
                                                    Behavior on color { ColorAnimation { duration: 110 } }
                                                }

                                                Row {
                                                    visible: dayCellWrap.dots.length > 0
                                                    opacity: dayCellWrap.modelData.muted ? 0.35 : 1.0
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    anchors.bottom: parent.bottom
                                                    anchors.bottomMargin: 4.5
                                                    spacing: 2

                                                    Repeater {
                                                        model: dayCellWrap.dots
                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: 3.5
                                                            height: 3.5
                                                            radius: 1.75
                                                            color: modelData
                                                        }
                                                    }
                                                }

                                                MouseArea {
                                                    id: dayCellMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        const key = String(dayCellWrap.modelData.key || "");
                                                        const closeMonth = (root.calViewMode === "month");
                                                        Qt.callLater(() => root.calSelectDateKey(key, closeMonth));
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Selected-Day Agenda + Quick-Add Bar pinned directly below the animated week rows
                    ColumnLayout {
                        id: calAgendaPanel
                        readonly property bool shown: root.calViewMode === "today"
                        anchors.top: calWeeksCol.bottom
                        anchors.topMargin: 6
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        opacity: shown ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: shown
                        spacing: 8
                        clip: true

                        Behavior on opacity {
                            NumberAnimation { duration: calAgendaPanel.shown ? 180 : 100; easing.type: Easing.OutCubic }
                        }

                        // Subtle hairline divider separating week strip and day agenda
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            Layout.topMargin: 2
                            color: "#16ffffff"
                        }

                        // Subtle Thai / Global holiday & yearly special-date banners
                        ColumnLayout {
                            visible: root.calSelectedHoliday !== null || root.calSelectedSpecials.length > 0
                            Layout.fillWidth: true
                            spacing: 3

                            Rectangle {
                                visible: root.calSelectedHoliday !== null
                                Layout.fillWidth: true
                                Layout.preferredHeight: 20
                                radius: 6
                                color: "#12ffffff"

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    spacing: 5

                                    Rectangle {
                                        Layout.alignment: Qt.AlignVCenter
                                        width: 5
                                        height: 5
                                        radius: 2.5
                                        color: (root.calSelectedHoliday && root.calSelectedHoliday.isPublic)
                                            ? "#f38ba8"
                                            : "#f9e2af"
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignVCenter
                                        elide: Text.ElideRight
                                        text: root.calSelectedHoliday ? root.calSelectedHoliday.name : ""
                                        color: (root.calSelectedHoliday && root.calSelectedHoliday.isPublic)
                                            ? "#f3a0b2"
                                            : "#f9e2af"
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                        font.weight: Font.DemiBold
                                    }
                                }
                            }

                            Repeater {
                                model: root.calSelectedSpecials
                                delegate: Rectangle {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 20
                                    radius: 6
                                    color: "#12ffffff"

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 5

                                        Text {
                                            visible: !!(modelData.emote && modelData.emote.length > 0)
                                            Layout.alignment: Qt.AlignVCenter
                                            text: modelData.emote || ""
                                            font.pixelSize: 12
                                        }

                                        Rectangle {
                                            visible: !(modelData.emote && modelData.emote.length > 0)
                                            Layout.alignment: Qt.AlignVCenter
                                            width: 5
                                            height: 5
                                            radius: 2.5
                                            color: modelData.color
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            Layout.alignment: Qt.AlignVCenter
                                            elide: Text.ElideRight
                                            text: modelData.title
                                            color: modelData.color
                                            font.family: Theme.fontUI
                                            font.pixelSize: 9
                                            font.weight: Font.DemiBold
                                        }

                                        Text {
                                            visible: !!(modelData.yearsLabel && modelData.yearsLabel.length > 0)
                                            Layout.alignment: Qt.AlignVCenter
                                            text: modelData.yearsLabel || ""
                                            color: "#99cdd6f4"
                                            font.family: Theme.fontUI
                                            font.pixelSize: 9
                                            font.weight: Font.Medium
                                        }
                                    }
                                }
                            }
                        }

                        // Mini Google-Calendar scrollable hourly timeline (auto-scrolls to Now)
                        Item {
                            id: tlViewport
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true

                            Flickable {
                                id: calTimelineFlick
                                anchors.fill: parent
                                contentWidth: width
                                contentHeight: calTimelineCanvas.topPad + ((root.calTimelineEndMinutes - root.calTimelineStartHour * 60) / 60.0) * root.calHourHeight + 34
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                Component.onCompleted: Qt.callLater(root.calScrollTimelineSmart)

                                Item {
                                    id: calTimelineCanvas
                                    width: calTimelineFlick.width
                                    height: calTimelineFlick.contentHeight
                                    readonly property real topPad: 24
                                    readonly property real laneLeft: 38

                                    // Clicking empty timeline collapses any open flag checklist
                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: root.calExpandedFlagTime = ""
                                    }

                                    // Subtle "─── start ───" boundary marker above 00:00 (full width)
                                    RowLayout {
                                        x: 0
                                        y: 1
                                        width: calTimelineCanvas.width
                                        height: 12
                                        spacing: 6

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 1
                                            color: "#1cffffff"
                                        }

                                        Text {
                                            text: "start"
                                            color: "#58cdd6f4"
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 8
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 1
                                            color: "#1cffffff"
                                        }
                                    }

                                    // Subtle "─── end ───" boundary marker below 23:59 (full width)
                                    RowLayout {
                                        x: 0
                                        y: calTimelineCanvas.topPad + root.calTimelineY(root.calTimelineEndMinutes) + 17
                                        width: calTimelineCanvas.width
                                        height: 12
                                        spacing: 6

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 1
                                            color: "#1cffffff"
                                        }

                                        Text {
                                            text: "end"
                                            color: "#58cdd6f4"
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 8
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 1
                                            color: "#1cffffff"
                                        }
                                    }

                                    // Hour labels (00:00–23:00, plus 23:59 end mark) & subtle horizontal grid lines
                                    Repeater {
                                        model: root.calTimelineHours

                                        delegate: Item {
                                            required property int modelData
                                            readonly property real hy: calTimelineCanvas.topPad + root.calTimelineY(modelData)
                                            x: 0
                                            y: hy
                                            width: calTimelineCanvas.width
                                            height: 1

                                            Text {
                                                x: 0
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: modelData === root.calTimelineEndMinutes
                                                    ? "23:59"
                                                    : root.calPad2(Math.floor(modelData / 60)) + ":00"
                                                color: "#78cdd6f4"
                                                font.family: Theme.fontIcon
                                                font.pixelSize: 8
                                                // Hide only the colliding hour label so Now timestamp stays crisp with no overlap
                                                opacity: (root.calSelectedDateKey === root.calTodayKey
                                                    && Math.abs(modelData - root.calNowMinutes) < 20) ? 0.0 : 1.0
                                                Behavior on opacity { NumberAnimation { duration: 150 } }
                                            }

                                            Rectangle {
                                                x: calTimelineCanvas.laneLeft - 2
                                                width: calTimelineCanvas.width - calTimelineCanvas.laneLeft + 2
                                                height: 1
                                                color: "#12ffffff"
                                            }
                                        }
                                    }

                                    // Range event blocks (start-end time) with proportional height
                                    Repeater {
                                        model: root.calTimelineData.ranges

                                        delegate: Rectangle {
                                            id: tlBlock
                                            required property var modelData
                                            readonly property var entry: modelData ? modelData.entry : null
                                            readonly property var itemObj: entry ? entry.item : null
                                            readonly property bool isDone: !!(entry && entry.done)
                                            readonly property bool isRep: !!(entry && entry.isRep)
                                            readonly property color baseCol: (modelData && modelData.color) ? modelData.color : Theme.accent
                                            readonly property real blockY: calTimelineCanvas.topPad + root.calTimelineY(modelData ? modelData.startMin : 480)
                                            readonly property real blockH: Math.max(24, ((modelData ? (modelData.endMin - modelData.startMin) : 60) / 60.0) * root.calHourHeight - 2)
                                            readonly property int colIdx: (modelData && modelData.col) ? modelData.col : 0
                                            readonly property int colCnt: (modelData && modelData.cols) ? modelData.cols : 1
                                            readonly property bool hasStartFlag: !!(modelData && modelData.hasStartFlag)
                                            readonly property real laneW: calTimelineCanvas.width - calTimelineCanvas.laneLeft - 1
                                            readonly property real sideIndent: colIdx > 0 ? Math.min(36, colIdx * 12) : 0
                                            readonly property real baseTopMargin: tlBlock.hasStartFlag ? 14 : 6
                                            readonly property real stickyReserve: (tlBlock.blockH >= 34 && tlBlock.subDetail.length > 0) ? 34 : 22
                                            readonly property real stickyOffset: Math.max(0, Math.min(Math.max(0, blockH - baseTopMargin - stickyReserve), calTimelineFlick.contentY - (blockY + 1)))
                                            readonly property var overlapPalette: ["#89b4fa", "#a6e3a1", "#f9e2af", "#cba6f7", "#89dceb", "#fab387"]
                                            readonly property color effectiveCol: (colIdx > 0 && String(baseCol).toLowerCase() === "#89b4fa")
                                                ? overlapPalette[colIdx % overlapPalette.length]
                                                : baseCol
                                            readonly property string subDetail: {
                                                if (!itemObj) return "";
                                                if (itemObj.note && String(itemObj.note).trim().length > 0) return String(itemObj.note).trim();
                                                if (itemObj.tag && String(itemObj.tag).trim().length > 0) return String(itemObj.tag).trim();
                                                return "";
                                            }

                                            x: calTimelineCanvas.laneLeft + sideIndent
                                            y: blockY + 1
                                            width: Math.max(80, laneW - sideIndent * 2)
                                            height: blockH
                                            radius: 8
                                            color: Qt.rgba(effectiveCol.r, effectiveCol.g, effectiveCol.b, 0.46)
                                            border.width: 0
                                            clip: true
                                            z: 2 + colIdx

                                            HoverHandler {
                                                id: tlBlockHover
                                            }

                                            ColumnLayout {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.leftMargin: 10
                                                anchors.rightMargin: 8
                                                anchors.topMargin: tlBlock.baseTopMargin + tlBlock.stickyOffset
                                                spacing: 2

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 4

                                                    Text {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        text: String((tlBlock.itemObj && tlBlock.itemObj.title) || "Event")
                                                        color: Theme.textPrimary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
                                                        elide: Text.ElideRight
                                                    }

                                                    // Hover Edit (opens Repeat editor for repeating items, inline edit for one-time items)
                                                    Rectangle {
                                                        opacity: tlBlockHover.hovered ? 1.0 : 0.0
                                                        enabled: tlBlockHover.hovered
                                                        width: 16
                                                        height: 16
                                                        radius: 4
                                                        color: tlEditMouse.containsMouse ? "#38ffffff" : "#1c11111b"

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: "󰏫"
                                                            color: Theme.textPrimary
                                                            font.family: Theme.fontIcon
                                                            font.pixelSize: 9
                                                        }

                                                        MouseArea {
                                                            id: tlEditMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                if (tlBlock.isRep) root.openRepeatEditor(tlBlock.itemObj);
                                                                else root.startEditCalendarItem(tlBlock.itemObj);
                                                            }
                                                        }
                                                    }

                                                    // Hover Delete (always reserves 16x16 slot so text never shifts on hover)
                                                    Rectangle {
                                                        visible: !tlBlock.isRep
                                                        opacity: tlBlockHover.hovered ? 1.0 : 0.0
                                                        enabled: !tlBlock.isRep && tlBlockHover.hovered
                                                        width: 16
                                                        height: 16
                                                        radius: 4
                                                        color: tlDelMouse.containsMouse ? "#45f38ba8" : "#1c11111b"

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: "×"
                                                            color: Theme.textPrimary
                                                            font.family: Theme.fontUI
                                                            font.pixelSize: 12
                                                            font.weight: Font.Medium
                                                        }

                                                        MouseArea {
                                                            id: tlDelMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: NovaDaemon.deleteCalendarItem(tlBlock.itemObj.id)
                                                        }
                                                    }
                                                }

                                                Text {
                                                    visible: tlBlock.blockH >= 34 && tlBlock.subDetail.length > 0
                                                    Layout.fillWidth: true
                                                    text: tlBlock.subDetail
                                                    color: Theme.textSecondary
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 8
                                                    elide: Text.ElideRight
                                                }

                                                Item { Layout.fillHeight: true }
                                            }
                                        }
                                    }

                                    // Single-time event chips (borderless pill matching range blocks — no black box or checklist)
                                    Repeater {
                                        model: root.calTimelineData.flags

                                        delegate: Item {
                                            id: flagNode
                                            required property var modelData
                                            readonly property var entries: (modelData && modelData.entries && modelData.entries.length > 0) ? modelData.entries : []
                                            readonly property bool isMerged: entries.length > 1
                                            readonly property string timeKey: String((modelData && modelData.timeLabel) || "")
                                            readonly property bool isExpanded: root.calExpandedFlagTime === timeKey
                                            readonly property bool inRange: !!(modelData && modelData.inRange)
                                            readonly property color rawCol: (modelData && modelData.color) ? modelData.color : "#a6e3a1"
                                            readonly property color flagCol: (inRange && String(rawCol).toLowerCase() === String((modelData && modelData.rangeColor) || "").toLowerCase())
                                                ? "#fab387"
                                                : rawCol
                                            readonly property var firstEntry: entries.length > 0 ? entries[0] : null
                                            readonly property var firstItem: firstEntry ? firstEntry.item : null
                                            readonly property real sideIndent: inRange ? 12 : 0

                                            x: calTimelineCanvas.laneLeft + sideIndent
                                            y: calTimelineCanvas.topPad + root.calTimelineY(modelData ? modelData.startMin : 480) - 10
                                            width: calTimelineCanvas.width - calTimelineCanvas.laneLeft - 1 - sideIndent * 2
                                            height: isExpanded ? (24 + flagExpandCard.implicitHeight) : 20
                                            z: isExpanded ? 10 : (flagHover.hovered ? 8 : 6)

                                            HoverHandler {
                                                id: flagHover
                                            }

                                            // Sleek borderless tinted event pill (dot + white name, auto-contrasts inside range blocks)
                                            Rectangle {
                                                id: flagPill
                                                x: 0
                                                y: 0
                                                height: 20
                                                width: Math.min(parent.width, flagPillRow.implicitWidth + 16)
                                                radius: 10
                                                color: Qt.rgba(flagNode.flagCol.r, flagNode.flagCol.g, flagNode.flagCol.b, flagNode.inRange ? 0.62 : 0.46)
                                                border.width: 0

                                                MouseArea {
                                                    anchors.fill: parent
                                                    cursorShape: flagNode.isMerged ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                    onClicked: {
                                                        if (flagNode.isMerged) {
                                                            root.calExpandedFlagTime = flagNode.isExpanded ? "" : flagNode.timeKey;
                                                        }
                                                    }
                                                }

                                                RowLayout {
                                                    id: flagPillRow
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 8
                                                    anchors.rightMargin: 6
                                                    spacing: 5

                                                    Rectangle {
                                                        Layout.minimumWidth: 6
                                                        Layout.preferredWidth: 6
                                                        Layout.maximumWidth: 6
                                                        Layout.minimumHeight: 6
                                                        Layout.preferredHeight: 6
                                                        Layout.maximumHeight: 6
                                                        radius: 3
                                                        color: Theme.textPrimary
                                                    }

                                                    Text {
                                                        text: {
                                                            if (!flagNode.firstItem) return flagNode.timeKey;
                                                            const ttl = String(flagNode.firstItem.title || "Event");
                                                            if (flagNode.isMerged) {
                                                                return ttl + " (+" + (flagNode.entries.length - 1) + ")";
                                                            }
                                                            return ttl;
                                                        }
                                                        color: Theme.textPrimary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                        font.weight: Font.DemiBold
                                                        elide: Text.ElideRight
                                                        Layout.maximumWidth: 168
                                                    }

                                                    // Single-item hover edit (opens Repeat editor for repeating items)
                                                    Rectangle {
                                                        visible: !flagNode.isMerged && !!flagNode.firstEntry
                                                        opacity: flagHover.hovered ? 1.0 : 0.0
                                                        enabled: !flagNode.isMerged && !!flagNode.firstEntry && flagHover.hovered
                                                        width: 13
                                                        height: 13
                                                        radius: 3
                                                        color: flEditMouse.containsMouse ? "#4089b4fa" : "transparent"

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: "󰏫"
                                                            color: flEditMouse.containsMouse ? Theme.accent : Theme.textSecondary
                                                            font.family: Theme.fontIcon
                                                            font.pixelSize: 8
                                                        }

                                                        MouseArea {
                                                            id: flEditMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                if (flagNode.firstEntry && flagNode.firstEntry.isRep) root.openRepeatEditor(flagNode.firstItem);
                                                                else root.startEditCalendarItem(flagNode.firstItem);
                                                            }
                                                        }
                                                    }

                                                    // Single-item hover delete (always reserves slot so pill never jumps on hover)
                                                    Rectangle {
                                                        visible: !flagNode.isMerged && !!(flagNode.firstEntry && !flagNode.firstEntry.isRep)
                                                        opacity: flagHover.hovered ? 1.0 : 0.0
                                                        enabled: !flagNode.isMerged && !!(flagNode.firstEntry && !flagNode.firstEntry.isRep) && flagHover.hovered
                                                        width: 13
                                                        height: 13
                                                        radius: 3
                                                        color: flDelMouse.containsMouse ? "#40f38ba8" : "transparent"

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: "×"
                                                            color: flDelMouse.containsMouse ? Theme.red : Theme.textSecondary
                                                            font.family: Theme.fontUI
                                                            font.pixelSize: 10
                                                        }

                                                        MouseArea {
                                                            id: flDelMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: NovaDaemon.deleteCalendarItem(flagNode.firstItem.id)
                                                        }
                                                    }

                                                    Text {
                                                        visible: flagNode.isMerged
                                                        text: flagNode.isExpanded ? "󰅃" : "󰅀"
                                                        color: flagNode.flagCol
                                                        font.family: Theme.fontIcon
                                                        font.pixelSize: 9
                                                    }
                                                }
                                            }

                                            // Expanded checklist card for merged same-time items
                                            Rectangle {
                                                id: flagExpandCard
                                                visible: flagNode.isMerged && flagNode.isExpanded
                                                x: 2
                                                y: 20
                                                width: parent.width - 6
                                                implicitHeight: flagExpandCol.implicitHeight + 8
                                                radius: 8
                                                color: "#f2181825"
                                                border.width: 0

                                                Column {
                                                    id: flagExpandCol
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.margins: 4
                                                    spacing: 2

                                                    Repeater {
                                                        model: flagNode.entries

                                                        delegate: Item {
                                                            id: feRow
                                                            required property var modelData
                                                            readonly property var itemObj: modelData ? modelData.item : null
                                                            readonly property bool isDone: !!(modelData && modelData.done)
                                                            readonly property bool isRep: !!(modelData && modelData.isRep)

                                                            width: flagExpandCol.width
                                                            height: 22

                                                            HoverHandler { id: feHover }

                                                            Rectangle {
                                                                anchors.fill: parent
                                                                radius: 5
                                                                color: feHover.hovered ? "#14ffffff" : "transparent"
                                                            }

                                                            RowLayout {
                                                                anchors.fill: parent
                                                                anchors.leftMargin: 4
                                                                anchors.rightMargin: 3
                                                                spacing: 6

                                                                Rectangle {
                                                                    width: 6
                                                                    height: 6
                                                                    radius: 3
                                                                    color: (feRow.itemObj && feRow.itemObj.color) ? feRow.itemObj.color : flagNode.flagCol
                                                                }

                                                                Text {
                                                                    Layout.fillWidth: true
                                                                    Layout.minimumWidth: 0
                                                                    text: String((feRow.itemObj && feRow.itemObj.title) || "Event")
                                                                    color: Theme.textPrimary
                                                                    font.family: Theme.fontUI
                                                                    font.pixelSize: 10
                                                                    elide: Text.ElideRight
                                                                }

                                                                Rectangle {
                                                                    visible: feHover.hovered
                                                                    width: 16
                                                                    height: 16
                                                                    radius: 4
                                                                    color: feEditMouse.containsMouse ? "#3589b4fa" : "transparent"

                                                                    Text {
                                                                        anchors.centerIn: parent
                                                                        text: "󰏫"
                                                                        color: feEditMouse.containsMouse ? Theme.accent : Theme.textSecondary
                                                                        font.family: Theme.fontIcon
                                                                        font.pixelSize: 9
                                                                    }

                                                                    MouseArea {
                                                                        id: feEditMouse
                                                                        anchors.fill: parent
                                                                        hoverEnabled: true
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        onClicked: {
                                                                            if (feRow.isRep) root.openRepeatEditor(feRow.itemObj);
                                                                            else root.startEditCalendarItem(feRow.itemObj);
                                                                        }
                                                                    }
                                                                }

                                                                Rectangle {
                                                                    visible: !feRow.isRep && feHover.hovered
                                                                    width: 16
                                                                    height: 16
                                                                    radius: 4
                                                                    color: feDelMouse.containsMouse ? "#35f38ba8" : "transparent"

                                                                    Text {
                                                                        anchors.centerIn: parent
                                                                        text: "×"
                                                                        color: feDelMouse.containsMouse ? Theme.red : Theme.textSecondary
                                                                        font.family: Theme.fontUI
                                                                        font.pixelSize: 12
                                                                    }

                                                                    MouseArea {
                                                                        id: feDelMouse
                                                                        anchors.fill: parent
                                                                        hoverEnabled: true
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        onClicked: NovaDaemon.deleteCalendarItem(feRow.itemObj.id)
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // Live "Now" indicator (timestamp in left time column, dot + line in content lane)
                                    Item {
                                        visible: root.calSelectedDateKey === root.calTodayKey
                                        x: 0
                                        y: calTimelineCanvas.topPad + root.calTimelineY(root.calNowMinutes) - 7
                                        width: calTimelineCanvas.width
                                        height: 14
                                        z: 7

                                        // Transparent live time (hours stay crisp and visible)
                                        Text {
                                            x: 0
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: root.calFormatNowLabel(root.calNowMinutes)
                                            color: "#fab387"
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 8
                                            font.weight: Font.Bold
                                        }

                                        Rectangle {
                                            x: calTimelineCanvas.laneLeft - 5
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 6
                                            height: 6
                                            radius: 3
                                            color: "#fab387"
                                        }

                                        Rectangle {
                                            x: calTimelineCanvas.laneLeft
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - calTimelineCanvas.laneLeft
                                            height: 1.5
                                            color: "#fab387"
                                        }
                                    }
                                }
                            }

                            // Smooth scroll animation for clicking the bottom-right next-event pill
                            NumberAnimation {
                                id: tlJumpAnim
                                target: calTimelineFlick
                                property: "contentY"
                                duration: 220
                                easing.type: Easing.OutCubic
                            }

                            function nextAfterNow() {
                                if (root.calSelectedDateKey !== root.calTodayKey) return null;
                                const list = (root.calDayData.schedule && root.calDayData.schedule.length > 0) ? root.calDayData.schedule : [];
                                const viewBot = calTimelineFlick.contentY + calTimelineFlick.height;
                                const hits = [];
                                for (let i = 0; i < list.length; i++) {
                                    const entry = list[i];
                                    if (!entry) continue;
                                    const stMin = root.calTimeSortMinutes(entry.start);
                                    if (stMin >= 24 * 60 || stMin <= root.calNowMinutes) continue;
                                    const yTop = calTimelineCanvas.topPad + root.calTimelineY(stMin);
                                    if (yTop > viewBot - 6) {
                                        hits.push({ entry: entry, stMin: stMin, y: yTop });
                                    }
                                }
                                if (hits.length === 0) return null;
                                hits.sort((a, b) => a.stMin - b.stMin);
                                const first = hits[0];
                                return {
                                    count: hits.length,
                                    time: String(first.entry.start || ""),
                                    title: String((first.entry.item && first.entry.item.title) || "Event"),
                                    color: (first.entry.item && first.entry.item.color) ? first.entry.item.color : "#fab387",
                                    targetY: Math.max(0, Math.min(Math.max(0, calTimelineFlick.contentHeight - calTimelineFlick.height), first.y - 24))
                                };
                            }

                            // Returns direction ("up" | "down") when today's Now line is scrolled out of view
                            function nowOffscreenDir() {
                                if (root.calSelectedDateKey !== root.calTodayKey) return "";
                                const nowY = calTimelineCanvas.topPad + root.calTimelineY(root.calNowMinutes);
                                if (nowY < calTimelineFlick.contentY + 6) return "up";
                                if (nowY > calTimelineFlick.contentY + calTimelineFlick.height - 6) return "down";
                                return "";
                            }

                            // Bottom-left compact "↑/↓ Now" pill to jump back to current time (fade-only, fixed position)
                            Rectangle {
                                id: tlNowPill
                                readonly property string dir: tlViewport.nowOffscreenDir()
                                property string _lastDir: "up"
                                onDirChanged: {
                                    if (dir !== "") _lastDir = dir;
                                }

                                x: calTimelineCanvas.laneLeft
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 4
                                width: 46
                                height: 20
                                radius: 10
                                color: tlNowMouse.containsMouse ? "#1affffff" : "#12ffffff"
                                opacity: dir !== "" ? 1.0 : 0.0
                                visible: opacity > 0.01
                                enabled: dir !== ""
                                z: 15

                                Behavior on opacity {
                                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                                }
                                Behavior on color {
                                    ColorAnimation { duration: 110 }
                                }

                                Row {
                                    anchors.centerIn: parent
                                    spacing: 4

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: tlNowPill._lastDir === "up" ? "↑" : "↓"
                                        color: "#fab387"
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                        font.weight: Font.Bold
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Now"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                        font.weight: Font.Bold
                                    }
                                }

                                MouseArea {
                                    id: tlNowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const maxY = Math.max(0, calTimelineFlick.contentHeight - calTimelineFlick.height);
                                        const target = root.calTimelineY(root.calNowMinutes - 75);
                                        tlJumpAnim.to = Math.max(0, Math.min(maxY, target));
                                        tlJumpAnim.restart();
                                    }
                                }
                            }

                            // Bottom-right compact upcoming event count pill (e.g. "↓ 2")
                            Rectangle {
                                id: tlNextPill
                                readonly property var info: tlViewport.nextAfterNow()
                                property var _lastInfo: null
                                onInfoChanged: {
                                    if (info !== null) _lastInfo = info;
                                }

                                anchors.right: parent.right
                                anchors.rightMargin: 2
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 4
                                width: 34
                                height: 20
                                radius: 10
                                color: "#12ffffff"
                                opacity: info !== null ? 1.0 : 0.0
                                visible: opacity > 0.01 && _lastInfo !== null
                                enabled: info !== null
                                z: 15

                                Behavior on opacity {
                                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                                }

                                Row {
                                    id: tlNextRow
                                    anchors.centerIn: parent
                                    spacing: 4

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "↓"
                                        color: tlNextPill._lastInfo ? tlNextPill._lastInfo.color : "#89b4fa"
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                        font.weight: Font.Bold
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 10
                                        horizontalAlignment: Text.AlignHCenter
                                        text: tlNextPill._lastInfo ? String(tlNextPill._lastInfo.count) : ""
                                        color: Theme.textPrimary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 9
                                        font.weight: Font.Bold
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (!tlNextPill.info) return;
                                        tlJumpAnim.to = tlNextPill.info.targetY;
                                        tlJumpAnim.restart();
                                    }
                                }
                            }
                        }

                        // Always-visible inline quick-add / edit bar (every event requires a valid time)
                        Rectangle {
                            id: quickAddBar
                            readonly property bool isEditing: root.calEditingItemId !== ""
                            readonly property bool hasError: root.calInputError.length > 0
                            Layout.fillWidth: true
                            Layout.minimumHeight: 32
                            Layout.preferredHeight: 32
                            Layout.maximumHeight: 32
                            radius: 9
                            color: hasError
                                ? "#28f38ba8"
                                : (isEditing ? "#2289b4fa" : (quickAddInput.activeFocus ? "#1affffff" : "#12ffffff"))
                            border.width: 0

                            Behavior on color { ColorAnimation { duration: 120 } }

                            // Borderless fade-only error hint directly above the input bar
                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.top
                                anchors.bottomMargin: 6
                                height: 24
                                radius: 8
                                color: "#eb2a1822"
                                opacity: (quickAddBar.hasError && !root.calColorPickerOpen) ? 1.0 : 0.0
                                visible: opacity > 0.01
                                z: 18

                                Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                                Text {
                                    anchors.centerIn: parent
                                    text: root.calInputError
                                    color: Theme.red
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    font.weight: Font.DemiBold
                                }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 9
                                anchors.rightMargin: 8
                                spacing: 6

                                Item {
                                    Layout.minimumWidth: 14
                                    Layout.preferredWidth: 14
                                    Layout.maximumWidth: 14
                                    Layout.fillHeight: true

                                    Text {
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: quickAddBar.isEditing ? 0 : -1
                                        text: quickAddBar.isEditing ? "󰏫" : "+"
                                        color: quickAddBar.hasError
                                            ? Theme.red
                                            : ((quickAddInput.activeFocus || quickAddBar.isEditing) ? Theme.accent : Theme.textMuted)
                                        Behavior on color { ColorAnimation { duration: 120 } }
                                        font.family: quickAddBar.isEditing ? Theme.fontIcon : Theme.fontUI
                                        font.pixelSize: quickAddBar.isEditing ? 11 : 14
                                        font.weight: Font.Medium
                                    }
                                }

                                Item {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true

                                    TextInput {
                                        id: quickAddInput
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        height: 20
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: Theme.textPrimary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        selectByMouse: true
                                        clip: true
                                        onTextChanged: {
                                            if (root.calInputError.length > 0) {
                                                root.calInputError = "";
                                                calInputErrTimer.stop();
                                            }
                                        }
                                        onActiveFocusChanged: {
                                            if (activeFocus) IslandState.navZone = "content";
                                        }
                                        onAccepted: {
                                            const txt = text.trim();
                                            if (txt.length === 0) {
                                                if (quickAddBar.isEditing) root.cancelEditCalendarItem();
                                                return;
                                            }
                                            const ok = quickAddBar.isEditing
                                                ? root.saveEditedCalendarItem(root.calEditingItemObj, txt)
                                                : root.addQuickTask(txt);
                                            if (ok) {
                                                text = "";
                                                focus = false;
                                                if (calCardHover.hovered) Qt.callLater(root.ensureCalNavFocus);
                                                else if (IslandState.navZone === "content") IslandState.navZone = "main";
                                            }
                                        }
                                        Keys.onEscapePressed: event => {
                                            root.calInputError = "";
                                            calInputErrTimer.stop();
                                            if (quickAddBar.isEditing) root.cancelEditCalendarItem();
                                            else {
                                                text = "";
                                                focus = false;
                                                if (IslandState.navZone === "content") IslandState.navZone = "main";
                                            }
                                            event.accepted = true;
                                        }
                                    }

                                    Text {
                                        visible: quickAddInput.text.length === 0
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        verticalAlignment: Text.AlignVCenter
                                        elide: Text.ElideRight
                                        text: quickAddBar.isEditing ? "Edit event…" : root.calQuickAddPlaceholder
                                        color: Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                    }
                                }

                                Rectangle {
                                    visible: quickAddBar.isEditing
                                    width: 18
                                    height: 18
                                    radius: 5
                                    color: "#28ffffff"

                                    Text {
                                        anchors.centerIn: parent
                                        text: "×"
                                        color: Theme.textSecondary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 12
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.cancelEditCalendarItem()
                                    }
                                }

                                // Borderless color picker trigger at very right (click to toggle bar, scroll/right-click to cycle)
                                Rectangle {
                                    id: calColorDotBtn
                                    Layout.minimumWidth: 20
                                    Layout.preferredWidth: 20
                                    Layout.maximumWidth: 20
                                    Layout.minimumHeight: 20
                                    Layout.preferredHeight: 20
                                    Layout.maximumHeight: 20
                                    radius: 10
                                    color: (root.calColorPickerOpen || calColorDotMouse.containsMouse)
                                        ? (quickAddBar.hasError
                                            ? Qt.rgba(Qt.color(Theme.red).r, Qt.color(Theme.red).g, Qt.color(Theme.red).b, 0.28)
                                            : Qt.rgba(Qt.color(root.calPickedColor).r, Qt.color(root.calPickedColor).g, Qt.color(root.calPickedColor).b, 0.28))
                                        : "transparent"

                                    Behavior on color { ColorAnimation { duration: 120 } }

                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 11
                                        height: 11
                                        radius: 5.5
                                        color: quickAddBar.hasError ? Theme.red : root.calPickedColor

                                        Behavior on color { ColorAnimation { duration: 120 } }
                                    }

                                    MouseArea {
                                        id: calColorDotMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                                        onClicked: mouse => {
                                            if (mouse.button === Qt.RightButton) root.cycleCalPickedColor(1);
                                            else root.calColorPickerOpen = !root.calColorPickerOpen;
                                        }
                                        onWheel: wheel => root.cycleCalPickedColor(wheel.angleDelta.y > 0 ? -1 : 1)
                                    }
                                }
                            }

                            // Full-width borderless frosted color selector bar directly above quick-add
                            Rectangle {
                                id: calColorBar
                                readonly property bool open: root.calColorPickerOpen
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.top
                                anchors.bottomMargin: 6
                                height: 34
                                radius: 10
                                color: "#12ffffff"
                                opacity: open ? 1.0 : 0.0
                                visible: opacity > 0.01
                                enabled: open
                                z: 20

                                Behavior on opacity {
                                    NumberAnimation { duration: calColorBar.open ? 140 : 100; easing.type: Easing.OutCubic }
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    spacing: 0

                                    Repeater {
                                        model: root.calColorChoices

                                        delegate: Item {
                                            id: swatchWrap
                                            required property string modelData
                                            readonly property bool isChosen: root.calPickedColor.toLowerCase() === modelData.toLowerCase()

                                            Layout.fillWidth: true
                                            Layout.preferredWidth: 1
                                            Layout.fillHeight: true

                                            // Soft glow halo on active/hovered swatch
                                            Rectangle {
                                                anchors.centerIn: parent
                                                width: 26
                                                height: 26
                                                radius: 13
                                                color: Qt.rgba(Qt.color(swatchWrap.modelData).r, Qt.color(swatchWrap.modelData).g, Qt.color(swatchWrap.modelData).b, swatchWrap.isChosen ? 0.28 : (swatchMouse.containsMouse ? 0.18 : 0.0))

                                                Behavior on color { ColorAnimation { duration: 110 } }
                                            }

                                            // Swatch circle
                                            Rectangle {
                                                anchors.centerIn: parent
                                                width: 20
                                                height: 20
                                                radius: 10
                                                color: swatchWrap.modelData
                                                scale: swatchMouse.pressed ? 0.92 : (swatchMouse.containsMouse ? 1.08 : 1.0)

                                                Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

                                                Text {
                                                    visible: swatchWrap.isChosen
                                                    anchors.centerIn: parent
                                                    text: "✓"
                                                    color: "#11111b"
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 10
                                                    font.weight: Font.Bold
                                                }
                                            }

                                            MouseArea {
                                                id: swatchMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    root.calPickedColor = swatchWrap.modelData;
                                                    root.calColorPickerOpen = false;
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    }
                }

                // ---- In-place Repeat View (list + End/Edit/Delete + compact editor) ----
                Item {
                    id: calRepeatView
                    visible: root.calViewMode === "repeat"
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    // LIST MODE (Active | Archive | Special sub-tabs)
                    ColumnLayout {
                        anchors.fill: parent
                        visible: !root.calRepEditing && !root.calSpecEditing
                        spacing: 6

                        // Borderless segmented sub-tabs: Active | Archive | Special
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 26
                            radius: 8
                            color: "#0fffffff"

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 2
                                spacing: 2

                                Rectangle {
                                    readonly property bool active: root.calRepTab === "active"
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: 6
                                    color: active ? "#24ffffff" : (tabActM.containsMouse ? "#12ffffff" : "transparent")
                                    Behavior on color { ColorAnimation { duration: 110 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "Active (" + root.calActiveRepeats.length + ")"
                                        color: parent.active ? Theme.textPrimary : Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: parent.active ? Font.DemiBold : Font.Medium
                                    }

                                    MouseArea {
                                        id: tabActM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.calRepConfirmDeleteId = "";
                                            calRepDelTimer.stop();
                                            root.calRepTab = "active";
                                        }
                                    }
                                }

                                Rectangle {
                                    readonly property bool active: root.calRepTab === "archive"
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: 6
                                    color: active ? "#24ffffff" : (tabArchM.containsMouse ? "#12ffffff" : "transparent")
                                    Behavior on color { ColorAnimation { duration: 110 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "Archive (" + root.calEndedRepeats.length + ")"
                                        color: parent.active ? Theme.textPrimary : Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: parent.active ? Font.DemiBold : Font.Medium
                                    }

                                    MouseArea {
                                        id: tabArchM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.calRepConfirmDeleteId = "";
                                            calRepDelTimer.stop();
                                            root.calRepTab = "archive";
                                        }
                                    }
                                }

                                Rectangle {
                                    readonly property bool active: root.calRepTab === "special"
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: 6
                                    color: active ? "#24ffffff" : (tabSpecM.containsMouse ? "#12ffffff" : "transparent")
                                    Behavior on color { ColorAnimation { duration: 110 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "Special (" + root.calSpecialItems.length + ")"
                                        color: parent.active ? Theme.textPrimary : Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: parent.active ? Font.DemiBold : Font.Medium
                                    }

                                    MouseArea {
                                        id: tabSpecM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.calRepConfirmDeleteId = "";
                                            calRepDelTimer.stop();
                                            root.calRepTab = "special";
                                        }
                                    }
                                }
                            }
                        }

                        Flickable {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            contentWidth: width
                            contentHeight: repListCol.implicitHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            Column {
                                id: repListCol
                                readonly property bool inArchive: root.calRepTab === "archive"
                                readonly property bool inSpecial: root.calRepTab === "special"
                                readonly property var rows: inSpecial
                                    ? root.calSpecialItems
                                    : (inArchive ? root.calEndedRepeats : root.calActiveRepeats)
                                width: parent.width
                                spacing: 5

                                Repeater {
                                    model: repListCol.rows

                                    delegate: Rectangle {
                                        id: repRow
                                        required property var modelData
                                        readonly property bool isArchived: repListCol.inArchive
                                        readonly property bool isSpecial: repListCol.inSpecial
                                        readonly property bool confirmingDelete: (isArchived || isSpecial) && root.calRepConfirmDeleteId === String((modelData && modelData.id) || "")
                                        width: repListCol.width
                                        height: 44
                                        radius: 9
                                        color: repRowHover.hovered ? "#1cffffff" : "#10ffffff"
                                        opacity: isArchived ? 0.84 : 1.0
                                        Behavior on color { ColorAnimation { duration: 110 } }

                                        HoverHandler { id: repRowHover }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 8

                                            readonly property var specParsed: repRow.isSpecial
                                                ? root.calParseSpecialTitle(repRow.modelData ? repRow.modelData.title : "")
                                                : null

                                            Text {
                                                visible: !!(parent.specParsed && parent.specParsed.emote.length > 0)
                                                Layout.alignment: Qt.AlignVCenter
                                                text: (parent.specParsed && parent.specParsed.emote) ? parent.specParsed.emote : ""
                                                font.pixelSize: 15
                                            }

                                            Rectangle {
                                                visible: !(parent.specParsed && parent.specParsed.emote.length > 0)
                                                width: 8
                                                height: 8
                                                radius: 4
                                                color: (repRow.modelData && repRow.modelData.color) ? repRow.modelData.color : "#89b4fa"
                                            }

                                            Column {
                                                Layout.fillWidth: true
                                                spacing: 1

                                                Text {
                                                    width: parent.width
                                                    text: repRow.isSpecial
                                                        ? root.calParseSpecialTitle(repRow.modelData ? repRow.modelData.title : "").title
                                                        : String((repRow.modelData && repRow.modelData.title) || "Event")
                                                    color: repRow.isArchived ? Theme.textSecondary : Theme.textPrimary
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 11
                                                    font.weight: Font.DemiBold
                                                    elide: Text.ElideRight
                                                }

                                                Text {
                                                    width: parent.width
                                                    text: repRow.isSpecial
                                                        ? root.calSpecialSummary(repRow.modelData)
                                                        : root.calRepeatSummary(repRow.modelData)
                                                    color: "#99cdd6f4"
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 9
                                                    elide: Text.ElideRight
                                                }
                                            }
                                        }

                                        // Right-aligned hover actions (soft frosted slate matches hovered row cleanly)
                                        Rectangle {
                                            anchors.right: parent.right
                                            anchors.rightMargin: 8
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: repActRow.implicitWidth + 6
                                            height: 26
                                            radius: 7
                                            color: "#f03a3c48"
                                            opacity: (repRowHover.hovered || repRow.confirmingDelete) ? 1.0 : 0.0
                                            visible: opacity > 0.01
                                            enabled: repRowHover.hovered || repRow.confirmingDelete
                                            Behavior on opacity { NumberAnimation { duration: 110 } }

                                            Row {
                                                id: repActRow
                                                anchors.centerIn: parent
                                                spacing: 2

                                                Rectangle {
                                                    width: 20
                                                    height: 20
                                                    radius: 5
                                                    color: repEditM.containsMouse ? "#3889b4fa" : "transparent"

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: "󰏫"
                                                        color: repEditM.containsMouse ? Theme.accent : Theme.textSecondary
                                                        font.family: Theme.fontIcon
                                                        font.pixelSize: 10
                                                    }

                                                    MouseArea {
                                                        id: repEditM
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            if (repRow.isSpecial) root.openSpecialEditor(repRow.modelData);
                                                            else root.openRepeatEditor(repRow.modelData);
                                                        }
                                                    }
                                                }

                                                // Archive (active tab) / Restore (archive tab) — preserves all past days
                                                Rectangle {
                                                    visible: !repRow.isSpecial
                                                    width: 20
                                                    height: 20
                                                    radius: 5
                                                    color: repArchM.containsMouse
                                                        ? (repRow.isArchived ? "#38a6e3a1" : "#38f9e2af")
                                                        : "transparent"

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: repRow.isArchived ? "󰑖" : "󱈎"
                                                        color: repArchM.containsMouse
                                                            ? (repRow.isArchived ? "#a6e3a1" : "#f9e2af")
                                                            : Theme.textSecondary
                                                        font.family: Theme.fontIcon
                                                        font.pixelSize: 11
                                                    }

                                                    MouseArea {
                                                        id: repArchM
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            if (repRow.isArchived) root.restoreRepeatItem(repRow.modelData);
                                                            else root.archiveRepeatItem(repRow.modelData);
                                                        }
                                                    }
                                                }

                                                // Delete in Archive & Special tabs, with 2-click confirmation
                                                Rectangle {
                                                    visible: repRow.isArchived || repRow.isSpecial
                                                    width: repRow.confirmingDelete ? 46 : 20
                                                    height: 20
                                                    radius: 5
                                                    color: repRow.confirmingDelete
                                                        ? "#55f38ba8"
                                                        : (repDelM.containsMouse ? "#38f38ba8" : "transparent")
                                                    Behavior on color { ColorAnimation { duration: 110 } }

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: repRow.confirmingDelete ? "Delete?" : "×"
                                                        color: (repRow.confirmingDelete || repDelM.containsMouse) ? Theme.red : Theme.textSecondary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: repRow.confirmingDelete ? 9 : 13
                                                        font.weight: repRow.confirmingDelete ? Font.Bold : Font.Normal
                                                    }

                                                    MouseArea {
                                                        id: repDelM
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            const id = String((repRow.modelData && repRow.modelData.id) || "");
                                                            if (!id) return;
                                                            if (repRow.confirmingDelete) {
                                                                calRepDelTimer.stop();
                                                                root.calRepConfirmDeleteId = "";
                                                                NovaDaemon.deleteCalendarItem(id);
                                                            } else {
                                                                root.calRepConfirmDeleteId = id;
                                                                calRepDelTimer.restart();
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Empty state
                                Item {
                                    visible: repListCol.rows.length === 0
                                    width: repListCol.width
                                    height: 196

                                    Column {
                                        anchors.centerIn: parent
                                        spacing: 6

                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: repListCol.inSpecial ? "󰦠" : (repListCol.inArchive ? "󱈎" : "󰑖")
                                            color: "#60cdd6f4"
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 22
                                        }

                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: repListCol.inSpecial
                                                ? "No special dates"
                                                : (repListCol.inArchive ? "No archived repeats" : "No active repeats")
                                            color: Theme.textMuted
                                            font.family: Theme.fontUI
                                            font.pixelSize: 10
                                        }
                                    }
                                }
                            }
                        }

                        // Bottom Add button (Repeat or Special date)
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 9
                            color: repListCol.inSpecial
                                ? (addRepM.containsMouse ? "#2ccba6f7" : "#1acba6f7")
                                : (addRepM.containsMouse ? "#2889b4fa" : "#1889b4fa")
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: repListCol.inSpecial ? "+ Add special date" : "+ Add repeat"
                                color: repListCol.inSpecial ? "#e2cbfb" : "#b4d0fb"
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                id: addRepM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (repListCol.inSpecial) root.openSpecialEditor(null);
                                    else root.openRepeatEditor(null);
                                }
                            }
                        }
                    }

                    // EDITOR MODE
                    ColumnLayout {
                        anchors.fill: parent
                        visible: root.calRepEditing
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: "#16ffffff"
                        }

                        // Title input
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 30
                            radius: 8
                            color: "#14ffffff"

                            TextInput {
                                id: calRepTitleInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                selectByMouse: true
                                clip: true
                                onTextChanged: if (root.calRepError) root.calRepError = ""
                                onAccepted: calRepNoteInput.forceActiveFocus()
                                Keys.onEscapePressed: event => { root.closeRepeatEditor(); event.accepted = true; }
                            }

                            Text {
                                visible: calRepTitleInput.text.length === 0
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                text: "Class or event name"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }

                        // Section / note input (e.g. 760001)
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 28
                            radius: 8
                            color: "#14ffffff"

                            TextInput {
                                id: calRepNoteInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                selectByMouse: true
                                clip: true
                                onTextChanged: if (root.calRepError) root.calRepError = ""
                                onAccepted: calRepStartInput.forceActiveFocus()
                                Keys.onEscapePressed: event => { root.closeRepeatEditor(); event.accepted = true; }
                            }

                            Text {
                                visible: calRepNoteInput.text.length === 0
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                text: "Section or note (optional)"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                        }

                        // Weekday chips (Mon–Sun)
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Repeater {
                                model: [
                                    { dow: 1, lbl: "M" },
                                    { dow: 2, lbl: "T" },
                                    { dow: 3, lbl: "W" },
                                    { dow: 4, lbl: "T" },
                                    { dow: 5, lbl: "F" },
                                    { dow: 6, lbl: "S" },
                                    { dow: 0, lbl: "S" }
                                ]

                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool active: root.calRepDays.indexOf(modelData.dow) !== -1
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 28
                                    radius: 7
                                    color: active ? "#3889b4fa" : (repDayM.containsMouse ? "#1affffff" : "#10ffffff")
                                    Behavior on color { ColorAnimation { duration: 100 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: parent.modelData.lbl
                                        color: parent.active ? "#e6ffffff" : Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: parent.active ? Font.Bold : Font.Medium
                                    }

                                    MouseArea {
                                        id: repDayM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.toggleRepDay(parent.modelData.dow)
                                    }
                                }
                            }
                        }

                        // Start & End time row
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 30
                                radius: 8
                                color: "#14ffffff"

                                TextInput {
                                    id: calRepStartInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: Theme.textPrimary
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 11
                                    selectByMouse: true
                                    onTextChanged: if (root.calRepError) root.calRepError = ""
                                    onAccepted: calRepEndInput.forceActiveFocus()
                                    Keys.onEscapePressed: event => { root.closeRepeatEditor(); event.accepted = true; }
                                }

                                Text {
                                    visible: calRepStartInput.text.length === 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.leftMargin: 10
                                    text: "Start (1300)"
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 30
                                radius: 8
                                color: "#14ffffff"

                                TextInput {
                                    id: calRepEndInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: Theme.textPrimary
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 11
                                    selectByMouse: true
                                    onTextChanged: if (root.calRepError) root.calRepError = ""
                                    onAccepted: calRepUntilInput.forceActiveFocus()
                                    Keys.onEscapePressed: event => { root.closeRepeatEditor(); event.accepted = true; }
                                }

                                Text {
                                    visible: calRepEndInput.text.length === 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.leftMargin: 10
                                    text: "End (opt)"
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                }
                            }
                        }

                        // From & Until date row (YYYY-MM-DD)
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Column {
                                Layout.fillWidth: true
                                spacing: 3

                                Text {
                                    text: "From"
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                }

                                Rectangle {
                                    width: parent.width
                                    height: 28
                                    radius: 8
                                    color: "#14ffffff"

                                    TextInput {
                                        id: calRepFromInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 9
                                        anchors.rightMargin: 9
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: Theme.textPrimary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 10
                                        selectByMouse: true
                                        onTextChanged: if (root.calRepError) root.calRepError = ""
                                        Keys.onEscapePressed: event => { root.closeRepeatEditor(); event.accepted = true; }
                                    }

                                    Text {
                                        visible: calRepFromInput.text.length === 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: parent.left
                                        anchors.leftMargin: 9
                                        text: "YYYY-MM-DD"
                                        color: Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                    }
                                }
                            }

                            Column {
                                Layout.fillWidth: true
                                spacing: 3

                                Text {
                                    text: "Until (blank = forever)"
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                }

                                Rectangle {
                                    width: parent.width
                                    height: 28
                                    radius: 8
                                    color: "#14ffffff"

                                    TextInput {
                                        id: calRepUntilInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 9
                                        anchors.rightMargin: 9
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: Theme.textPrimary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 10
                                        selectByMouse: true
                                        onTextChanged: if (root.calRepError) root.calRepError = ""
                                        onAccepted: root.saveRepeatItem()
                                        Keys.onEscapePressed: event => { root.closeRepeatEditor(); event.accepted = true; }
                                    }

                                    Text {
                                        visible: calRepUntilInput.text.length === 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: parent.left
                                        anchors.leftMargin: 9
                                        text: "YYYY-MM-DD"
                                        color: Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                    }
                                }
                            }
                        }

                        // Color swatch row
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Repeater {
                                model: root.calColorChoices

                                delegate: Item {
                                    id: repSwatch
                                    required property string modelData
                                    readonly property bool picked: root.calRepColor.toLowerCase() === modelData.toLowerCase()
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 26

                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: repSwatch.picked ? 22 : (repSwM.containsMouse ? 20 : 18)
                                        height: width
                                        radius: width / 2
                                        color: Qt.rgba(Qt.color(repSwatch.modelData).r, Qt.color(repSwatch.modelData).g, Qt.color(repSwatch.modelData).b, repSwatch.picked ? 0.30 : (repSwM.containsMouse ? 0.22 : 0.0))

                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: repSwatch.picked ? 14 : 12
                                            height: width
                                            radius: width / 2
                                            color: repSwatch.modelData

                                            Text {
                                                visible: repSwatch.picked
                                                anchors.centerIn: parent
                                                text: "✓"
                                                color: "#11111b"
                                                font.family: Theme.fontUI
                                                font.pixelSize: 8
                                                font.weight: Font.Black
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: repSwM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.calRepColor = repSwatch.modelData
                                    }
                                }
                            }
                        }

                        // Inline validation error
                        Rectangle {
                            visible: root.calRepError.length > 0
                            Layout.fillWidth: true
                            Layout.preferredHeight: 24
                            radius: 7
                            color: "#28f38ba8"

                            Text {
                                anchors.centerIn: parent
                                text: root.calRepError
                                color: Theme.red
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: Font.DemiBold
                            }
                        }

                        Item { Layout.fillHeight: true }

                        // Cancel / Save actions
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                radius: 9
                                color: repCancelM.containsMouse ? "#24ffffff" : "#14ffffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: "Cancel"
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                }

                                MouseArea {
                                    id: repCancelM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.closeRepeatEditor()
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                radius: 9
                                color: repSaveM.containsMouse ? "#4289b4fa" : "#2c89b4fa"

                                Text {
                                    anchors.centerIn: parent
                                    text: root.calRepEditId ? "Save" : "Add"
                                    color: "#e6ffffff"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                }

                                MouseArea {
                                    id: repSaveM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.saveRepeatItem()
                                }
                            }
                        }
                    }

                    // SPECIAL DATE EDITOR MODE (yearly birthdays, anniversaries, milestones)
                    ColumnLayout {
                        anchors.fill: parent
                        visible: root.calSpecEditing
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: "#16ffffff"
                        }

                        // Title input
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 8
                            color: "#14ffffff"

                            TextInput {
                                id: calSpecTitleInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                selectByMouse: true
                                clip: true
                                onTextChanged: if (root.calSpecError) root.calSpecError = ""
                                onAccepted: calSpecDateInput.forceActiveFocus()
                                Keys.onEscapePressed: event => { root.closeSpecialEditor(); event.accepted = true; }
                            }

                            Text {
                                visible: calSpecTitleInput.text.length === 0
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                text: "emote | content (e.g. 🎂 | Birthday)"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }

                        // Date (DD-MM) + optional start/birth year side by side
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 3

                                Text {
                                    text: "Date (DD-MM)"
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 30
                                    radius: 8
                                    color: "#14ffffff"

                                    TextInput {
                                        id: calSpecDateInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: Theme.textPrimary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        selectByMouse: true
                                        onTextChanged: if (root.calSpecError) root.calSpecError = ""
                                        onAccepted: calSpecYearInput.forceActiveFocus()
                                        Keys.onEscapePressed: event => { root.closeSpecialEditor(); event.accepted = true; }
                                    }

                                    Text {
                                        visible: calSpecDateInput.text.length === 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: parent.left
                                        anchors.leftMargin: 10
                                        text: "08-01"
                                        color: Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 3

                                Text {
                                    text: "Year (optional)"
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 30
                                    radius: 8
                                    color: "#14ffffff"

                                    TextInput {
                                        id: calSpecYearInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: Theme.textPrimary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        selectByMouse: true
                                        onTextChanged: if (root.calSpecError) root.calSpecError = ""
                                        onAccepted: root.saveSpecialItem()
                                        Keys.onEscapePressed: event => { root.closeSpecialEditor(); event.accepted = true; }
                                    }

                                    Text {
                                        visible: calSpecYearInput.text.length === 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: parent.left
                                        anchors.leftMargin: 10
                                        text: "e.g. 2005"
                                        color: Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                    }
                                }
                            }
                        }

                        // Color swatch picker (default mauve #cba6f7)
                        Row {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: root.calColorChoices
                                delegate: Rectangle {
                                    id: specSwatch
                                    required property string modelData
                                    readonly property bool picked: String(root.calSpecColor || "").toLowerCase() === modelData.toLowerCase()
                                    width: 18
                                    height: 18
                                    radius: 9
                                    color: modelData
                                    scale: picked ? 1.18 : 1.0
                                    border.width: picked ? 2 : 0
                                    border.color: "#f2ffffff"
                                    Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.calSpecColor = specSwatch.modelData
                                    }
                                }
                            }
                        }

                        // Inline validation error
                        Rectangle {
                            visible: root.calSpecError.length > 0
                            Layout.fillWidth: true
                            Layout.preferredHeight: 24
                            radius: 7
                            color: "#28f38ba8"

                            Text {
                                anchors.centerIn: parent
                                text: root.calSpecError
                                color: Theme.red
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: Font.DemiBold
                            }
                        }

                        Item { Layout.fillHeight: true }

                        // Cancel / Save actions
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                radius: 9
                                color: specCancelM.containsMouse ? "#24ffffff" : "#14ffffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: "Cancel"
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                }

                                MouseArea {
                                    id: specCancelM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.closeSpecialEditor()
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                radius: 9
                                color: specSaveM.containsMouse ? "#42cba6f7" : "#2ccba6f7"

                                Text {
                                    anchors.centerIn: parent
                                    text: root.calSpecEditId ? "Save" : "Add"
                                    color: "#e6ffffff"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                }

                                MouseArea {
                                    id: specSaveM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.saveSpecialItem()
                                }
                            }
                        }
                    }
                }
            }
        }

        // ---- COLUMN 2 (316px): 2x2 Selectors · Sliders + Wave Battery · 4x2 Quick Toggles ----
        QuickControlsColumn {
            rightPanelMode: rightPanel.rightPanelMode
            onToggleOverlay: mode => rightPanel.togglePanel(mode)
            onWifiRadioToggled: willEnable => {
                if (!willEnable) {
                    rightPanel.setPanel(rightPanel.rightPanelMode === "wifi" ? "wifi" : "");
                    SystemState.setWifiScanning(false);
                } else if (rightPanel.rightPanelMode === "wifi") {
                    SystemState.setWifiScanning(true);
                }
            }
            onBtRadioToggled: willEnable => {
                if (!willEnable) rightPanel.stopBtScanTimeout();
            }
        }

        // ---- COLUMN 3 (316px): Adaptive Notifications / Overlay <-> Media Player + Synced Lyrics ----
        ColumnLayout {
            id: rightCol
            Layout.minimumWidth: 316
            Layout.preferredWidth: 316
            Layout.maximumWidth: 316
            Layout.fillHeight: true
            spacing: Theme.spaceSm

            RightAdaptivePanel {
                id: rightPanel
            }

            MediaPlayerCard {
                id: mediaCard
                targetHeight: rightPanel.targetMediaHeight
            }

            // Bottom-Left (36x316): Icon-Only 4-Button Power Strip
        }
    }
}
