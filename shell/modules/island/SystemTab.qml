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

// Modular Bento System Control Center (988x370 — balanced 316 | 316 | 316):
// Left (316):   Today/Week Agenda <-> Full Month Calendar View (inline quick-add + event dots)
// Center (316): 2x2 Selector Pills (55px) · Sliders + Wave Battery (88px) · 4x2 Icon Toggles (61px = 128px)
// Right (316):  Notifications <-> Wi-Fi / Bluetooth / Sound / Display Switcher (212px) · Media Player (128px)
Item {
    id: root

    readonly property int preferredWidth: 988
    readonly property int preferredHeight: 370
    property var panelWindow: null

    // Right-panel overlay state: "" (closed) | "wifi" | "bluetooth" | "sound" | "display"
    property string rightPanelMode: ""
    property string _overlayKind: "wifi"
    onRightPanelModeChanged: {
        if (root.rightPanelMode === "wifi" || root.rightPanelMode === "bluetooth") {
            root._overlayKind = root.rightPanelMode;
        }
    }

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

    property var pendingWifiNet: null
    property var activeWifiAttempt: null
    property string wifiStatusError: ""
    property bool showWifiPassword: false

    readonly property var pendingApprovalsList: NovaDaemon.pendingApprovals || []
    readonly property var pendingQuestionsList: NovaDaemon.pendingQuestions || []
    readonly property int rightBadgeCount: NotifService.count + pendingApprovalsList.length + pendingQuestionsList.length
    readonly property bool hasUrgentRight: pendingApprovalsList.length > 0 || pendingQuestionsList.length > 0

    // Active MPRIS media player (prefer playing player, otherwise first available)
    readonly property var activePlayer: {
        const list = Mpris.players.values;
        if (!list || list.length === 0) return null;
        let fallback = null;
        for (let i = 0; i < list.length; i++) {
            const p = list[i];
            if (!p) continue;
            if (p.isPlaying) return p;
            if (!fallback) fallback = p;
        }
        return fallback;
    }

    // Shared stereo PipeWire spectrum visualizer feed (single MediaViz process across collapsed notch & SystemTab)
    readonly property int vizBarCount: MediaViz.barCount
    readonly property bool mediaPosActive: IslandState.open
        && IslandState.activeTab === "system"
        && !!(root.activePlayer && root.activePlayer.isPlaying)

    Timer {
        id: mediaPosTimer
        interval: 100
        repeat: true
        running: root.mediaPosActive
        onTriggered: {
            if (root.activePlayer && root.activePlayer.positionSupported) {
                root.activePlayer.positionChanged();
            }
        }
    }

    function formatMediaTime(sec) {
        const total = Math.max(0, Math.floor(Number(sec || 0)));
        const h = Math.floor(total / 3600);
        const m = Math.floor((total % 3600) / 60);
        const s = total % 60;
        const ss = s < 10 ? ("0" + s) : String(s);
        if (h > 0) {
            const mm = m < 10 ? ("0" + m) : String(m);
            return h + ":" + mm + ":" + ss;
        }
        return m + ":" + ss;
    }

    Timer {
        id: wifiErrTimer
        interval: 4000
        onTriggered: root.wifiStatusError = ""
    }

    Timer {
        id: wifiPwdFocusTimer
        interval: 70
        repeat: false
        onTriggered: {
            if (root.pendingWifiNet !== null) wifiPwdInput.forceActiveFocus();
        }
    }

    Timer {
        id: quickAddFocusTimer
        interval: 70
        repeat: false
        onTriggered: {
            if (root.showQuickAddTask) quickAddInput.forceActiveFocus();
        }
    }

    Connections {
        target: SystemState
        function onWifiNeedsPassword(ssid, reason) {
            const targetSsid = String(ssid || "").trim();
            if (!targetSsid) return;
            const nets = SystemState.wifiNetworks;
            let matched = null;
            for (let i = 0; i < nets.length; i++) {
                if (nets[i] && String(nets[i].name || "") === targetSsid) {
                    matched = nets[i];
                    break;
                }
            }
            root.pendingWifiNet = matched || { name: targetSsid };
            root.showWifiPassword = false;
            root.wifiStatusError = String(reason || "Password required");
            wifiErrTimer.restart();
            wifiPwdInput.text = "";
            IslandState.navZone = "content";
            wifiPwdFocusTimer.restart();
        }
    }

    Timer {
        id: btScanTimeout
        interval: 18000
        onTriggered: SystemState.setBtDiscovering(false)
    }

    Connections {
        target: root.activeWifiAttempt
        ignoreUnknownSignals: true
        function onConnectionFailed(reason) {
            if (reason === ConnectionFailReason.NoSecrets && root.activeWifiAttempt) {
                root.pendingWifiNet = root.activeWifiAttempt;
                root.wifiStatusError = "Password required";
                wifiErrTimer.restart();
                Qt.callLater(() => wifiPwdInput.forceActiveFocus());
            } else if (reason === ConnectionFailReason.WifiAuthTimeout || reason === ConnectionFailReason.WifiClientFailed) {
                root.wifiStatusError = "Authentication failed";
                wifiErrTimer.restart();
            } else {
                root.wifiStatusError = "Connection failed";
                wifiErrTimer.restart();
            }
        }
    }

    function setRightPanel(mode) {
        const next = mode || "";
        SystemState.wifiPanelOpen = (next === "wifi");
        SystemState.btPanelOpen = (next === "bluetooth");
        if (next !== "wifi") {
            root.pendingWifiNet = null;
            root.wifiStatusError = "";
            root.showWifiPassword = false;
            SystemState.setWifiScanning(false);
        }
        if (next !== "bluetooth") {
            btScanTimeout.stop();
            SystemState.setBtDiscovering(false);
        }
        root.rightPanelMode = next;
        if (next === "wifi") {
            if (SystemState.wifiEnabled) {
                SystemState.requestWifiRescan();
            }
        } else if (next === "bluetooth") {
            if (SystemState.btEnabled) {
                SystemState.requestBtScan();
                btScanTimeout.restart();
            }
        } else if (next === "sound") {
            SystemState.refreshAudioSinks();
        } else if (next === "display") {
            SystemState.refreshDisplays();
        }
        if (IslandState.activeTab === "system" && next !== "wifi" && IslandState.navZone === "content") {
            IslandState.navZone = "main";
        }
    }

    function toggleRightPanel(mode) {
        if (root.rightPanelMode === mode) {
            root.setRightPanel("");
        } else {
            root.setRightPanel(mode);
        }
    }

    function resetRightPanel() {
        root.setRightPanel("");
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
        if (root.pendingWifiNet !== null) {
            root.cancelWifiPassword();
            return true;
        }
        if (root.rightPanelMode !== "") {
            root.resetRightPanel();
            return true;
        }
        if (root._calHoverFocused) {
            root._calHoverFocused = false;
            if (IslandState.navZone === "content") IslandState.navZone = "main";
            return true;
        }
        return false;
    }

    function submitWifiPassword() {
        if (!root.pendingWifiNet) return;
        const ssid = String(root.pendingWifiNet.name || "").trim();
        const pwd = wifiPwdInput.text;
        if (!pwd || pwd.length === 0) {
            root.wifiStatusError = "Enter a password";
            wifiErrTimer.restart();
            return;
        }
        root.pendingWifiNet = null;
        root.wifiStatusError = "";
        root.showWifiPassword = false;
        wifiPwdInput.text = "";
        if (IslandState.navZone === "content") IslandState.navZone = "main";
        SystemState.wifiConnectWithPsk(ssid, pwd);
    }

    function cancelWifiPassword() {
        wifiPwdFocusTimer.stop();
        root.pendingWifiNet = null;
        root.showWifiPassword = false;
        wifiPwdInput.text = "";
        if (IslandState.navZone === "content") IslandState.navZone = "main";
    }

    function activateWifiNetwork(net) {
        if (!net) return;
        root.wifiStatusError = "";
        if (net.connected) {
            SystemState.wifiDisconnectNet(net);
            return;
        }
        if (net.known || !SystemState.wifiIsSecured(net)) {
            SystemState.wifiConnect(net);
        } else {
            root.pendingWifiNet = net;
            root.showWifiPassword = false;
            wifiPwdInput.text = "";
            IslandState.navZone = "content";
            wifiPwdFocusTimer.restart();
        }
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

    function isApprovalBypassSandbox(req) {
        if (!req) return false;
        if (req.risk && Array.isArray(req.risk.tags) && req.risk.tags.indexOf("sandbox-bypass") !== -1) return true;
        const args = req.toolArgs;
        if (!args || typeof args !== "object") return false;
        const keys = ["BypassSandbox", "bypassSandbox", "bypass_sandbox"];
        for (let i = 0; i < keys.length; i++) {
            const v = args[keys[i]];
            if (v === true || String(v).trim().toLowerCase() === "true") return true;
        }
        return false;
    }

    Component.onCompleted: {
        refreshNow();
        resetRightPanel();
    }

    Component.onDestruction: {
        btScanTimeout.stop();
        SystemState.wifiPanelOpen = false;
        SystemState.btPanelOpen = false;
        SystemState.setWifiScanning(false);
        SystemState.setBtDiscovering(false);
    }

    function ensureCalNavFocus() {
        if (!IslandState.open || IslandState.activeTab !== "system") return;
        if (!calCardHover.hovered) return;
        if (root.calViewMode === "repeat" || root.calRepEditing || root.calSpecEditing) return;
        if (quickAddInput.activeFocus || wifiPwdInput.activeFocus || root.calEditingItemId !== "") return;
        root._calHoverFocused = true;
        IslandState.navZone = "content";
        calNavHost.forceActiveFocus();
        Qt.callLater(() => {
            if (IslandState.open && IslandState.activeTab === "system" && calCardHover.hovered
                && root.calViewMode !== "repeat" && !root.calRepEditing && !root.calSpecEditing
                && !quickAddInput.activeFocus && !wifiPwdInput.activeFocus && root.calEditingItemId === "") {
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
            root.resetRightPanel();
        }
        function onActiveTabChanged() {
            if (IslandState.open && IslandState.activeTab === "system") {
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
                root.resetRightPanel();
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
                        if (!root.calRepEditing && !root.calSpecEditing && !quickAddInput.activeFocus && !wifiPwdInput.activeFocus && root.calEditingItemId === "" && IslandState.navZone === "content") {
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
                    if (root.calViewMode === "repeat" || root.calRepEditing || root.calSpecEditing || quickAddInput.activeFocus || wifiPwdInput.activeFocus) return;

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
        ColumnLayout {
            id: centerCol
            Layout.minimumWidth: 316
            Layout.preferredWidth: 316
            Layout.maximumWidth: 316
            Layout.fillHeight: true
            spacing: 6

            // Section 1 (118px): 2x2 Wide Selector Pills (56px each; 118+6+88 = 212px aligns with right top card)
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: 118
                Layout.preferredHeight: 118
                Layout.maximumHeight: 118
                columns: 2
                rowSpacing: 6
                columnSpacing: 6

                // Wi-Fi selector (Left-click: right-panel list, Right-click: toggle radio)
                Rectangle {
                    id: wifiPill
                    readonly property bool isConnected: SystemState.networkConnected
                    readonly property bool isOn: SystemState.wifiEnabled || isConnected
                    readonly property bool isViewing: root.rightPanelMode === "wifi"

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 56
                    Layout.preferredHeight: 56
                    Layout.maximumHeight: 56
                    radius: 14
                    color: wifiPill.isViewing
                        ? "#4289b4fa"
                        : (wifiPill.isConnected
                            ? "#2c89b4fa"
                            : (wifiPill.isOn ? "#1c89b4fa" : (wifiPillMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)))
                    border.width: 0
                    scale: wifiPillMouse.pressed ? 0.96 : 1.0

                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 9
                        spacing: 8

                        Rectangle {
                            Layout.minimumWidth: 34
                            Layout.preferredWidth: 34
                            Layout.maximumWidth: 34
                            Layout.minimumHeight: 34
                            Layout.preferredHeight: 34
                            Layout.maximumHeight: 34
                            radius: 17
                            color: wifiPill.isConnected
                                ? "#4889b4fa"
                                : (wifiPill.isOn ? "#2e89b4fa" : "#18ffffff")

                            Text {
                                anchors.centerIn: parent
                                text: SystemState.networkIcon
                                color: wifiPill.isConnected ? "#e6ffffff" : (wifiPill.isOn ? "#ccffffff" : Theme.textMuted)
                                font.family: Theme.fontIcon
                                font.pixelSize: 15
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0

                            Text {
                                Layout.fillWidth: true
                                text: SystemState.isWired ? "Ethernet" : "Wi-Fi"
                                color: wifiPill.isOn ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: {
                                    if (SystemState.isWired) return "Connected";
                                    if (!SystemState.wifiEnabled) return "Off";
                                    if (SystemState.wifiSsid.length > 0) return SystemState.wifiSsid;
                                    return "Not connected";
                                }
                                color: wifiPill.isConnected ? Theme.textSecondary : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                elide: Text.ElideRight
                            }
                        }

                        Text {
                            text: "›"
                            color: wifiPill.isViewing ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 15
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: wifiPillMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) {
                                const willEnable = !SystemState.wifiEnabled;
                                SystemState.toggleWifi();
                                if (!willEnable) {
                                    root.pendingWifiNet = null;
                                    SystemState.setWifiScanning(false);
                                } else if (root.rightPanelMode === "wifi") {
                                    SystemState.setWifiScanning(true);
                                }
                            } else {
                                root.toggleRightPanel("wifi");
                            }
                        }
                    }
                }

                // Bluetooth selector (Left-click: right-panel list, Right-click: toggle radio)
                Rectangle {
                    id: btPill
                    readonly property bool isOn: SystemState.btEnabled
                    readonly property bool isConnected: SystemState.btConnectedCount > 0
                    readonly property bool isViewing: root.rightPanelMode === "bluetooth"

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 56
                    Layout.preferredHeight: 56
                    Layout.maximumHeight: 56
                    radius: 14
                    color: btPill.isViewing
                        ? "#42b4befe"
                        : (btPill.isConnected
                            ? "#2cb4befe"
                            : (btPill.isOn ? "#1eb4befe" : (btPillMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)))
                    border.width: 0
                    scale: btPillMouse.pressed ? 0.96 : 1.0

                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 9
                        spacing: 8

                        Rectangle {
                            Layout.minimumWidth: 34
                            Layout.preferredWidth: 34
                            Layout.maximumWidth: 34
                            Layout.minimumHeight: 34
                            Layout.preferredHeight: 34
                            Layout.maximumHeight: 34
                            radius: 17
                            color: btPill.isOn ? "#46b4befe" : "#18ffffff"

                            Text {
                                anchors.centerIn: parent
                                text: btPill.isOn ? "󰂯" : "󰂲"
                                color: btPill.isOn ? "#e6ffffff" : Theme.textMuted
                                font.family: Theme.fontIcon
                                font.pixelSize: 15
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0

                            Text {
                                Layout.fillWidth: true
                                text: "Bluetooth"
                                color: btPill.isOn ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: {
                                    if (!btPill.isOn) return "Off";
                                    if (SystemState.btConnectedCount > 1) return SystemState.btConnectedCount + " connected";
                                    if (SystemState.btConnectedName.length > 0) return SystemState.btConnectedName;
                                    return "On";
                                }
                                color: btPill.isConnected ? Theme.textSecondary : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                elide: Text.ElideRight
                            }
                        }

                        Text {
                            text: "›"
                            color: btPill.isViewing ? "#b4befe" : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 15
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: btPillMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) {
                                const willEnable = !SystemState.btEnabled;
                                if (!willEnable) {
                                    btScanTimeout.stop();
                                    SystemState.setBtDiscovering(false);
                                }
                                SystemState.toggleBluetooth();
                            } else {
                                root.toggleRightPanel("bluetooth");
                            }
                        }
                    }
                }

                // Sound output selector (Left-click: right-panel native PipeWire list, Right-click: mute)
                Rectangle {
                    id: soundPill
                    readonly property bool isMuted: SystemState.audioMuted
                    readonly property bool isViewing: root.rightPanelMode === "sound"

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 56
                    Layout.preferredHeight: 56
                    Layout.maximumHeight: 56
                    radius: 14
                    color: soundPill.isViewing
                        ? "#4289dceb"
                        : (!soundPill.isMuted
                            ? "#2489dceb"
                            : (soundPillMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard))
                    border.width: 0
                    scale: soundPillMouse.pressed ? 0.96 : 1.0

                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 9
                        spacing: 8

                        Rectangle {
                            Layout.minimumWidth: 34
                            Layout.preferredWidth: 34
                            Layout.maximumWidth: 34
                            Layout.minimumHeight: 34
                            Layout.preferredHeight: 34
                            Layout.maximumHeight: 34
                            radius: 17
                            color: soundPill.isMuted ? "#18ffffff" : "#4489dceb"

                            Text {
                                anchors.centerIn: parent
                                text: soundPill.isMuted ? "󰖁" : "󰋋"
                                color: soundPill.isMuted ? Theme.textMuted : "#e6ffffff"
                                font.family: Theme.fontIcon
                                font.pixelSize: 15
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0

                            Text {
                                Layout.fillWidth: true
                                text: "Sound"
                                color: soundPill.isMuted ? Theme.textSecondary : Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: soundPill.isMuted ? "Muted" : SystemState.defaultSinkShortName
                                color: soundPill.isMuted ? Theme.textMuted : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                elide: Text.ElideRight
                            }
                        }

                        Text {
                            text: "›"
                            color: soundPill.isViewing ? Theme.cyan : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 15
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: soundPillMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) SystemState.toggleMute();
                            else root.toggleRightPanel("sound");
                        }
                    }
                }

                // Display cast mode selector (Left-click: right-panel Laptop/Extend/Mirror/External)
                Rectangle {
                    id: dispPill
                    readonly property bool hasExt: SystemState.hasExternalMonitor
                    readonly property bool isViewing: root.rightPanelMode === "display"

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 56
                    Layout.preferredHeight: 56
                    Layout.maximumHeight: 56
                    radius: 14
                    color: dispPill.isViewing
                        ? "#42cba6f7"
                        : (dispPill.hasExt
                            ? "#2acba6f7"
                            : (dispPillMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard))
                    border.width: 0
                    scale: dispPillMouse.pressed ? 0.96 : 1.0

                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 9
                        spacing: 8

                        Rectangle {
                            Layout.minimumWidth: 34
                            Layout.preferredWidth: 34
                            Layout.maximumWidth: 34
                            Layout.minimumHeight: 34
                            Layout.preferredHeight: 34
                            Layout.maximumHeight: 34
                            radius: 17
                            color: dispPill.hasExt ? "#48cba6f7" : "#18ffffff"

                            Text {
                                anchors.centerIn: parent
                                text: "󰍹"
                                color: dispPill.hasExt ? "#e6ffffff" : Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 15
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0

                            Text {
                                Layout.fillWidth: true
                                text: "Display"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: SystemState.displayCastLabel
                                color: dispPill.hasExt ? Theme.textSecondary : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                elide: Text.ElideRight
                            }
                        }

                        Text {
                            text: "›"
                            color: dispPill.isViewing ? "#cba6f7" : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 15
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: dispPillMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggleRightPanel("display")
                    }
                }
            }

            // Section 2 (88px): Frosted Slider Cards (cols 1-3) + Framed Wave Battery Card (col 4)
            RowLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: 88
                Layout.preferredHeight: 88
                Layout.maximumHeight: 88
                spacing: 6

                // Two stacked frosted slider cards (previous thin-track style, compact height)
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 6

                    // Brightness slider card (40px)
                    Rectangle {
                        id: briTile
                        readonly property real frac: Math.max(0, Math.min(1.0, SystemState.brightnessPercent / 100.0))

                        Layout.fillWidth: true
                        Layout.minimumHeight: 41
                        Layout.preferredHeight: 41
                        Layout.maximumHeight: 41
                        radius: 13
                        color: Theme.surfaceCard

                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.NoButton
                            onWheel: wheel => SystemState.setBrightnessPercent(SystemState.brightnessPercent + (wheel.angleDelta.y > 0 ? 5 : -5))
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 10
                            spacing: 8

                            Rectangle {
                                Layout.minimumWidth: 26
                                Layout.preferredWidth: 26
                                Layout.maximumWidth: 26
                                Layout.minimumHeight: 26
                                Layout.preferredHeight: 26
                                Layout.maximumHeight: 26
                                radius: 13
                                color: "#18ffffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰖨"
                                    color: "#e6f9e2af"
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 13
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                ClippingRectangle {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: 10
                                    radius: 5
                                    color: "#16ffffff"

                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        width: briTile.frac > 0.01 ? Math.max(10, Math.round(parent.width * briTile.frac)) : 0
                                        radius: 5
                                        color: "#ccf9e2af"

                                        Behavior on width {
                                            enabled: !briDrag.pressed
                                            NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                                        }
                                    }
                                }

                                MouseArea {
                                    id: briDrag
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onPressed: mouse => SystemState.setBrightnessPercent((mouse.x / width) * 100)
                                    onPositionChanged: mouse => {
                                        if (pressed) SystemState.setBrightnessPercent((mouse.x / width) * 100);
                                    }
                                    onWheel: wheel => SystemState.setBrightnessPercent(SystemState.brightnessPercent + (wheel.angleDelta.y > 0 ? 5 : -5))
                                }
                            }
                        }
                    }

                    // Volume slider card (40px)
                    Rectangle {
                        id: volTile
                        readonly property real frac: SystemState.audioMuted ? 0 : Math.max(0, Math.min(1.0, SystemState.volumePercent / 100.0))

                        Layout.fillWidth: true
                        Layout.minimumHeight: 41
                        Layout.preferredHeight: 41
                        Layout.maximumHeight: 41
                        radius: 13
                        color: Theme.surfaceCard

                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.NoButton
                            onWheel: wheel => SystemState.adjustVolume(wheel.angleDelta.y > 0 ? 5 : -5)
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 10
                            spacing: 8

                            Rectangle {
                                Layout.minimumWidth: 26
                                Layout.preferredWidth: 26
                                Layout.maximumWidth: 26
                                Layout.minimumHeight: 26
                                Layout.preferredHeight: 26
                                Layout.maximumHeight: 26
                                radius: 13
                                color: volMuteMouse.containsMouse ? "#28ffffff" : "#18ffffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: SystemState.volumeIcon
                                    color: SystemState.audioMuted ? Theme.textMuted : "#e689b4fa"
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 13
                                    transform: Translate { x: SystemState.volumeIcon === "󰕿" ? -1.5 : 0 }
                                }

                                MouseArea {
                                    id: volMuteMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SystemState.toggleMute()
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                ClippingRectangle {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: 10
                                    radius: 5
                                    color: "#16ffffff"

                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        width: volTile.frac > 0.01 ? Math.max(10, Math.round(parent.width * volTile.frac)) : 0
                                        radius: 5
                                        color: SystemState.audioMuted ? "#26ffffff" : "#cc89b4fa"

                                        Behavior on width {
                                            enabled: !volDrag.pressed
                                            NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                                        }
                                    }
                                }

                                MouseArea {
                                    id: volDrag
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onPressed: mouse => SystemState.setVolumePercent((mouse.x / width) * 100)
                                    onPositionChanged: mouse => {
                                        if (pressed) SystemState.setVolumePercent((mouse.x / width) * 100);
                                    }
                                    onWheel: wheel => SystemState.adjustVolume(wheel.angleDelta.y > 0 ? 5 : -5)
                                }
                            }
                        }
                    }
                }

                // Framed Liquid-Wave Battery Card (outer grey slot 92x86, smaller dark wave box inset inside)
                Rectangle {
                    id: batWaveCard
                    readonly property int batPct: SystemState.batteryPercent
                    readonly property real frac: Math.max(0, Math.min(1.0, batPct / 100.0))
                    readonly property bool charging: SystemState.batteryCharging
                    readonly property color batAccent: SystemState.batteryCritical
                        ? Theme.red
                        : (SystemState.batteryWarning ? Theme.yellow : Theme.green)
                    readonly property real wattsVal: TaskMonitor.batWatts > 0.2
                        ? TaskMonitor.batWatts
                        : ((SystemState.battery && SystemState.battery.changeRate > 0.2) ? SystemState.battery.changeRate : 0)
                    readonly property bool isCappedIdle: SystemState.chargeLimitEnabled
                        && !SystemState.batteryCharging
                        && batWaveCard.batPct >= 75 && batWaveCard.batPct <= 82
                        && (SystemState.batteryFull || (SystemState.battery && SystemState.battery.state === UPowerDeviceState.PendingCharge))
                    readonly property string subLabel: {
                        if (!SystemState.hasBattery) return "AC";
                        if (batWaveCard.wattsVal >= 0.4) {
                            return (SystemState.batteryCharging ? "+" : "-") + batWaveCard.wattsVal.toFixed(1) + "W";
                        }
                        if (batWaveCard.isCappedIdle || SystemState.batteryFull) return "Plugged";
                        const secs = SystemState.battery
                            ? Math.round(SystemState.batteryCharging ? SystemState.battery.timeToFull : SystemState.battery.timeToEmpty)
                            : 0;
                        if (secs > 60) {
                            const h = Math.floor(secs / 3600);
                            const m = Math.floor((secs % 3600) / 60);
                            return h > 0 ? (h + "h " + m + "m") : (m + "m");
                        }
                        if (SystemState.batteryCharging) return "Charging";
                        return "";
                    }
                    property real wavePhase: 0.0

                    Layout.minimumWidth: 75
                    Layout.preferredWidth: 75
                    Layout.maximumWidth: 75
                    Layout.fillHeight: true
                    radius: 13
                    color: Theme.surfaceCard

                    // Smaller inset 2-wave battery bar aligned with col 4 (Saver / Mute)
                    ClippingRectangle {
                        id: batWaveInner
                        anchors.fill: parent
                        anchors.margins: 4
                        radius: 10
                        color: "#3811111b"

                        Timer {
                            interval: 40
                            repeat: true
                            running: IslandState.open && IslandState.activeTab === "system"
                            onTriggered: {
                                const speed = batWaveCard.charging ? 0.14 : 0.065;
                                batWaveCard.wavePhase = (batWaveCard.wavePhase + speed) % (Math.PI * 200);
                                batWaveCanvas.requestPaint();
                            }
                        }

                        // Wave Canvas + exact wave-clipped split-color typography
                        // Text is light (#cdd6f4) above the wave and dark (#11111b) strictly inside the wave curve.
                        Canvas {
                            id: batWaveCanvas
                            anchors.fill: parent
                            antialiasing: true

                            property real frac: batWaveCard.frac
                            property color accent: batWaveCard.batAccent
                            property string pctText: SystemState.hasBattery ? String(batWaveCard.batPct) : "AC"
                            property string unitText: SystemState.hasBattery ? "%" : ""
                            property string subText: batWaveCard.subLabel
                            property bool isCharging: batWaveCard.charging

                            Behavior on frac {
                                NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                            }

                            Component.onCompleted: requestPaint()
                            onFracChanged: requestPaint()
                            onAccentChanged: requestPaint()
                            onPctTextChanged: requestPaint()
                            onSubTextChanged: requestPaint()
                            onIsChargingChanged: requestPaint()
                            onVisibleChanged: if (visible) requestPaint()

                            onPaint: {
                                const ctx = getContext("2d");
                                ctx.clearRect(0, 0, width, height);

                                const cr = Math.round(accent.r * 255);
                                const cg = Math.round(accent.g * 255);
                                const cb = Math.round(accent.b * 255);
                                const f = Math.max(0.08, Math.min(0.94, frac));
                                const baseY = height * (1.0 - f);
                                const phase = batWaveCard.wavePhase;
                                const ampScale = isCharging ? 1.15 : 0.9;

                                const buildWavePath = (yOffset, amp, freq, phaseVal) => {
                                    ctx.beginPath();
                                    ctx.moveTo(0, height);
                                    for (let x = 0; x <= width; x += 2) {
                                        const y = baseY + yOffset + Math.sin(x * freq + phaseVal) * (amp * ampScale);
                                        ctx.lineTo(x, y);
                                    }
                                    ctx.lineTo(width, height);
                                    ctx.closePath();
                                };

                                const drawBolt = (bx, by, col) => {
                                    ctx.save();
                                    ctx.beginPath();
                                    ctx.moveTo(bx + 4.5, by);
                                    ctx.lineTo(bx + 0.5, by + 5.8);
                                    ctx.lineTo(bx + 3.4, by + 5.8);
                                    ctx.lineTo(bx + 2.2, by + 10.5);
                                    ctx.lineTo(bx + 6.5, by + 4.6);
                                    ctx.lineTo(bx + 3.6, by + 4.6);
                                    ctx.closePath();
                                    ctx.fillStyle = col;
                                    ctx.fill();
                                    ctx.restore();
                                };

                                const drawBatteryText = (mainCol, softCol, boltCol) => {
                                    const cx = width * 0.5;
                                    const hasSub = subText.length > 0;
                                    const baselineY = hasSub ? (height * 0.5 + 3) : (height * 0.5 + 8);

                                    ctx.textBaseline = "alphabetic";
                                    ctx.textAlign = "left";

                                    ctx.font = "bold 22px \"Adwaita Sans\"";
                                    const numW = ctx.measureText(pctText).width;

                                    let unitW = 0;
                                    if (unitText.length > 0) {
                                        ctx.font = "bold 10px \"Adwaita Sans\"";
                                        unitW = ctx.measureText(unitText).width;
                                    }

                                    const boltW = isCharging ? 8 : 0;
                                    const boltGap = isCharging ? 2 : 0;
                                    const unitGap = unitText.length > 0 ? 1.5 : 0;
                                    const totalW = boltW + boltGap + numW + unitGap + unitW;
                                    let x = cx - totalW * 0.5;

                                    if (isCharging) {
                                        drawBolt(x, baselineY - 12, boltCol);
                                        x += boltW + boltGap;
                                    }

                                    ctx.font = "bold 22px \"Adwaita Sans\"";
                                    ctx.fillStyle = mainCol;
                                    ctx.fillText(pctText, x, baselineY);
                                    x += numW + unitGap;

                                    if (unitText.length > 0) {
                                        ctx.font = "bold 10px \"Adwaita Sans\"";
                                        ctx.fillStyle = softCol;
                                        ctx.fillText(unitText, x, baselineY);
                                    }

                                    if (hasSub) {
                                        ctx.font = "600 8px \"Adwaita Sans\"";
                                        ctx.textAlign = "center";
                                        ctx.fillStyle = softCol;
                                        ctx.fillText(subText, cx, baselineY + 12);
                                    }
                                };

                                // 1. Dry light text layer (visible above the waves)
                                drawBatteryText(
                                    "rgba(205, 214, 244, 0.90)",
                                    "rgba(205, 214, 244, 0.80)",
                                    "rgba(" + cr + "," + cg + "," + cb + ",0.95)"
                                );

                                // 2. Back translucent wave
                                buildWavePath(-3, 3.6, 0.068, -phase * 0.8 + 2.2);
                                ctx.fillStyle = "rgba(" + cr + "," + cg + "," + cb + ",0.35)";
                                ctx.fill();

                                // 3. Front wave + dark text strictly clipped inside the wave curve
                                ctx.save();
                                buildWavePath(1, 3.0, 0.062, phase * 1.0);
                                ctx.fillStyle = "rgba(" + cr + "," + cg + "," + cb + ",0.82)";
                                ctx.fill();
                                ctx.clip();

                                drawBatteryText(
                                    "rgba(17, 17, 27, 0.92)",
                                    "rgba(17, 17, 27, 0.78)",
                                    "rgba(17, 17, 27, 0.90)"
                                );
                                ctx.restore();
                            }
                        }
                    }
                }
            }

            // Section 3 (128px): 4x2 Icon Toggles (61px each — exact 128px match to Media Player card)
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: 130
                Layout.preferredHeight: 130
                Layout.maximumHeight: 130
                columns: 4
                rowSpacing: 6
                columnSpacing: 6

                // ---- ROW 1 (most used): Night · Awake · 80% Cap · Saver ----

                // Night Light (Mocha Peach #fab387 — hyprsunset, scroll adjusts Kelvin)
                Rectangle {
                    id: nlTile
                    readonly property bool isOn: SystemState.nightLightEnabled
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 62
                    Layout.preferredHeight: 62
                    Layout.maximumHeight: 62
                    radius: 13
                    color: isOn ? "#32fab387" : (nlMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: nlMouse.pressed ? 0.95 : 1.0
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 34
                        height: 34
                        radius: 17
                        color: nlTile.isOn ? "#48fab387" : "#18ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: "󰖔"
                            color: nlTile.isOn ? "#e6ffffff" : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 17
                        }
                    }

                    MouseArea {
                        id: nlMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SystemState.toggleNightLight()
                        onWheel: wheel => SystemState.adjustNightLightTemp(wheel.angleDelta.y > 0 ? -250 : 250)
                    }
                }

                // Stay Awake (Mocha Yellow #f9e2af — systemd-inhibit)
                Rectangle {
                    id: awakeTile
                    readonly property bool isOn: SystemState.stayAwakeEnabled
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 62
                    Layout.preferredHeight: 62
                    Layout.maximumHeight: 62
                    radius: 13
                    color: isOn ? "#30f9e2af" : (awakeMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: awakeMouse.pressed ? 0.95 : 1.0
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 34
                        height: 34
                        radius: 17
                        color: awakeTile.isOn ? "#48f9e2af" : "#18ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: "󰅶"
                            color: awakeTile.isOn ? "#e6ffffff" : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 17
                        }
                    }

                    MouseArea {
                        id: awakeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SystemState.toggleStayAwake()
                    }
                }

                // 80% Charge Cap (Mocha Green #a6e3a1 — hp-charge-limit-rs)
                Rectangle {
                    id: capTile
                    readonly property bool isOn: SystemState.chargeLimitEnabled
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 62
                    Layout.preferredHeight: 62
                    Layout.maximumHeight: 62
                    radius: 13
                    color: isOn
                        ? (capMouse.containsMouse ? "#3aa6e3a1" : "#2ca6e3a1")
                        : (capMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: capMouse.pressed ? 0.95 : 1.0
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 34
                        height: 34
                        radius: 17
                        color: capTile.isOn ? "#46a6e3a1" : "#18ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: capTile.isOn ? "󰂀" : "󰁹"
                            color: capTile.isOn ? "#e6ffffff" : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 17
                        }
                    }

                    MouseArea {
                        id: capMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SystemState.toggleChargeLimit()
                    }
                }

                // Uni Power Saver (Mocha Green #a6e3a1 — power-saver.sh: 48Hz + 30% + power-saver)
                Rectangle {
                    id: saverTile
                    readonly property bool isOn: SystemState.powerSaverActive
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 62
                    Layout.preferredHeight: 62
                    Layout.maximumHeight: 62
                    radius: 13
                    color: isOn ? "#2ca6e3a1" : (saverMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: saverMouse.pressed ? 0.95 : 1.0
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 34
                        height: 34
                        radius: 17
                        color: saverTile.isOn ? "#44a6e3a1" : "#18ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: ""
                            color: saverTile.isOn ? "#a6e3a1" : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 15
                        }
                    }

                    MouseArea {
                        id: saverMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SystemState.togglePowerSaver()
                    }
                }

                // ---- ROW 2 (situational): Rotate · DND · Mic · Mute ----

                // Auto-Rotate (Mocha Sky #89dceb — auto-rotate.service for 2-in-1 Envy x360)
                Rectangle {
                    id: rotTile
                    readonly property bool isOn: SystemState.autoRotateEnabled
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 62
                    Layout.preferredHeight: 62
                    Layout.maximumHeight: 62
                    radius: 13
                    color: isOn ? "#2c89dceb" : (rotMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: rotMouse.pressed ? 0.95 : 1.0
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 34
                        height: 34
                        radius: 17
                        color: rotTile.isOn ? "#4489dceb" : "#18ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: rotTile.isOn ? "󰑵" : "󰑷"
                            color: rotTile.isOn ? "#e6ffffff" : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 17
                        }
                    }

                    MouseArea {
                        id: rotMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SystemState.toggleAutoRotate()
                    }
                }

                // Do Not Disturb (Mocha Mauve #cba6f7)
                Rectangle {
                    id: dndTile
                    readonly property bool isOn: NotifService.dnd
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 62
                    Layout.preferredHeight: 62
                    Layout.maximumHeight: 62
                    radius: 13
                    color: isOn ? "#34cba6f7" : (dndMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: dndMouse.pressed ? 0.95 : 1.0
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 34
                        height: 34
                        radius: 17
                        color: dndTile.isOn ? "#48cba6f7" : "#18ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: dndTile.isOn ? "󰍶" : "󰍷"
                            color: dndTile.isOn ? "#e6ffffff" : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 17
                        }
                    }

                    MouseArea {
                        id: dndMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NotifService.toggleDnd()
                    }
                }

                // Mic Mute (Mocha Red #f38ba8 — PipeWire default audio source)
                Rectangle {
                    id: micTile
                    readonly property bool isOn: SystemState.micMuted
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 62
                    Layout.preferredHeight: 62
                    Layout.maximumHeight: 62
                    radius: 13
                    color: isOn ? "#2ef38ba8" : (micTileMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: micTileMouse.pressed ? 0.95 : 1.0
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 34
                        height: 34
                        radius: 17
                        color: micTile.isOn ? "#46f38ba8" : "#18ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: micTile.isOn ? "󰍭" : "󰍬"
                            color: micTile.isOn ? "#e6ffffff" : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 17
                        }
                    }

                    MouseArea {
                        id: micTileMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SystemState.toggleMicMute()
                    }
                }

                // Sound Mute (Mocha Red #f38ba8 — PipeWire default audio sink)
                Rectangle {
                    id: muteTile
                    readonly property bool isOn: SystemState.audioMuted
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumHeight: 62
                    Layout.preferredHeight: 62
                    Layout.maximumHeight: 62
                    radius: 13
                    color: isOn ? "#2ef38ba8" : (muteTileMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: muteTileMouse.pressed ? 0.95 : 1.0
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 34
                        height: 34
                        radius: 17
                        color: muteTile.isOn ? "#46f38ba8" : "#18ffffff"

                        Text {
                            anchors.centerIn: parent
                            text: muteTile.isOn ? "󰖁" : "󰕾"
                            color: muteTile.isOn ? "#e6ffffff" : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 17
                        }
                    }

                    MouseArea {
                        id: muteTileMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SystemState.toggleMute()
                    }
                }
            }
        }

        // ---- COLUMN 3 (316px): Adaptive Notifications / Overlay <-> Media Player + Synced Lyrics ----
        ColumnLayout {
            id: rightCol
            readonly property int totalAlertCount: NotifService.count + root.pendingApprovalsList.length + root.pendingQuestionsList.length
            readonly property bool isNotifsCompact: !notifsCard.inOverlay && totalAlertCount === 0
            readonly property int targetMediaHeight: {
                if (notifsCard.inOverlay) return 130;    // classic 212 + 6 + 130 = 348 (aligns with Column 2)
                if (totalAlertCount === 0) return 306;   // slim 36px strip + 6 + 306 expanded lyrics player
                // Auto-fit notifsCard to actual content height (53px chrome overhead), clamped to [114, 286]
                const needed = Math.max(114, Math.min(286, Math.ceil(notifsCol.implicitHeight) + 53));
                return 342 - needed;                     // 348 total - 6px gap - notifsCard height (56..228)
            }
            Layout.minimumWidth: 316
            Layout.preferredWidth: 316
            Layout.maximumWidth: 316
            Layout.fillHeight: true
            spacing: 6

            Rectangle {
                id: notifsCard
                readonly property bool inConnectivity: root.rightPanelMode === "wifi" || root.rightPanelMode === "bluetooth"
                readonly property bool inSound: root.rightPanelMode === "sound"
                readonly property bool inDisplay: root.rightPanelMode === "display"
                readonly property bool inOverlay: inConnectivity || inSound || inDisplay
                readonly property bool isBt: root._overlayKind === "bluetooth"
                readonly property bool radioOn: isBt ? SystemState.btEnabled : SystemState.wifiEnabled
                readonly property bool isScanning: isBt ? SystemState.btDiscovering : SystemState.wifiActivelyScanning

                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: rightCol.isNotifsCompact ? 11 : 13
                color: (rightCol.isNotifsCompact && NotifService.dnd) ? "#24cba6f7" : Theme.surfaceCard
                clip: true

                Behavior on color { ColorAnimation { duration: 140 } }

                // Unified Adaptive Header (slim status pill when idle <-> Notifications <-> Wi-Fi / BT / Sound / Display)
                Item {
                    id: notifsHeader
                    anchors.top: parent.top
                    anchors.topMargin: rightCol.isNotifsCompact ? 5 : 8
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.rightMargin: 9
                    height: 26

                    // Quick click on idle slim strip toggles DND
                    MouseArea {
                        anchors.fill: parent
                        enabled: rightCol.isNotifsCompact
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NotifService.toggleDnd()
                    }

                    // Notifications Header Layer
                    RowLayout {
                        id: notifHeaderRow
                        anchors.fill: parent
                        spacing: 7
                        opacity: !notifsCard.inOverlay ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: !notifsCard.inOverlay

                        Behavior on opacity {
                            NumberAnimation {
                                duration: !notifsCard.inOverlay ? 150 : 90
                                easing.type: !notifsCard.inOverlay ? Easing.OutQuart : Easing.OutQuad
                            }
                        }

                        Text {
                            visible: rightCol.isNotifsCompact
                            text: NotifService.dnd ? "󰍶" : "󰂚"
                            color: NotifService.dnd ? "#cba6f7" : Theme.textMuted
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }

                        Text {
                            text: "Notifications"
                            color: (rightCol.isNotifsCompact && NotifService.dnd) ? "#e6e0f8" : Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: rightCol.isNotifsCompact ? 11 : 12
                            font.weight: rightCol.isNotifsCompact ? Font.DemiBold : Font.Bold
                        }

                        Rectangle {
                            visible: NotifService.dnd && !rightCol.isNotifsCompact
                            implicitWidth: dndBadgeTxt.implicitWidth + 8
                            implicitHeight: 16
                            radius: 4
                            color: "#2ecba6f7"

                            Text {
                                id: dndBadgeTxt
                                anchors.centerIn: parent
                                text: "DND"
                                color: "#cba6f7"
                                font.family: Theme.fontUI
                                font.pixelSize: 8
                                font.weight: Font.Bold
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            visible: rightCol.isNotifsCompact
                            text: NotifService.dnd ? "Silenced" : "All caught up"
                            color: NotifService.dnd ? "#cba6f7" : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: NotifService.dnd ? Font.DemiBold : Font.Normal
                        }

                        Rectangle {
                            visible: NotifService.count > 0
                            implicitWidth: clrAllTxt.implicitWidth + 10
                            implicitHeight: 20
                            radius: 6
                            color: clrAllMouse.containsMouse ? "#35f38ba8" : "#16ffffff"

                            Behavior on color { ColorAnimation { duration: 110 } }

                            Text {
                                id: clrAllTxt
                                anchors.centerIn: parent
                                text: "Clear"
                                color: clrAllMouse.containsMouse ? Theme.red : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: clrAllMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: NotifService.clearAll()
                            }
                        }
                    }

                    // Connectivity Header Layer (Wi-Fi / Bluetooth)
                    RowLayout {
                        id: connHeaderRow
                        anchors.fill: parent
                        spacing: 7
                        opacity: notifsCard.inConnectivity ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: notifsCard.inConnectivity

                        Behavior on opacity {
                            NumberAnimation {
                                duration: notifsCard.inConnectivity ? 150 : 90
                                easing.type: notifsCard.inConnectivity ? Easing.OutQuart : Easing.OutQuad
                            }
                        }

                        Rectangle {
                            Layout.minimumWidth: 22
                            Layout.preferredWidth: 22
                            Layout.maximumWidth: 22
                            Layout.minimumHeight: 22
                            Layout.preferredHeight: 22
                            Layout.maximumHeight: 22
                            radius: 11
                            color: notifsCard.isBt ? "#30b4befe" : "#3089b4fa"

                            Behavior on color { ColorAnimation { duration: 180 } }

                            Text {
                                anchors.centerIn: parent
                                text: notifsCard.isBt ? "󰂯" : "󰤨"
                                color: notifsCard.isBt ? "#b4befe" : "#89b4fa"
                                font.family: Theme.fontIcon
                                font.pixelSize: 12

                                Behavior on color { ColorAnimation { duration: 180 } }
                            }
                        }

                        Text {
                            text: notifsCard.isBt ? "Bluetooth" : "Wi-Fi"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Bold
                        }

                        Item { Layout.fillWidth: true }

                        // Connectivity Scan pill with spinning icon
                        Rectangle {
                            visible: notifsCard.radioOn
                            implicitWidth: scanRow.implicitWidth + 12
                            implicitHeight: 20
                            radius: 6
                            color: notifsCard.isScanning
                                ? (notifsCard.isBt ? "#2eb4befe" : "#2e89b4fa")
                                : (scanMouse.containsMouse ? Theme.glassPillHover : "#18ffffff")

                            Behavior on implicitWidth { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 160 } }

                            Row {
                                id: scanRow
                                anchors.centerIn: parent
                                spacing: 4

                                Text {
                                    id: scanSpinIcon
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰑐"
                                    color: notifsCard.isScanning
                                        ? (notifsCard.isBt ? "#b4befe" : "#89b4fa")
                                        : Theme.textSecondary
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 10
                                    rotation: 0

                                    RotationAnimator on rotation {
                                        from: 0
                                        to: 360
                                        duration: 900
                                        loops: Animation.Infinite
                                        running: notifsCard.inConnectivity && notifsCard.radioOn && notifsCard.isScanning && IslandState.open
                                        onRunningChanged: {
                                            if (!running) scanSpinIcon.rotation = 0;
                                        }
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: notifsCard.isScanning ? "Scanning" : "Scan"
                                    color: notifsCard.isScanning
                                        ? (notifsCard.isBt ? "#b4befe" : "#89b4fa")
                                        : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    font.weight: Font.Medium
                                }
                            }

                            MouseArea {
                                id: scanMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (notifsCard.isBt) {
                                        if (SystemState.btDiscovering) {
                                            btScanTimeout.stop();
                                            SystemState.setBtDiscovering(false);
                                        } else {
                                            SystemState.requestBtScan();
                                            btScanTimeout.restart();
                                        }
                                    } else {
                                        SystemState.toggleWifiScanning();
                                    }
                                }
                            }
                        }

                        // Mobile ON/OFF Toggle Switch (36x20)
                        Rectangle {
                            Layout.minimumWidth: 36
                            Layout.preferredWidth: 36
                            Layout.maximumWidth: 36
                            Layout.minimumHeight: 20
                            Layout.preferredHeight: 20
                            Layout.maximumHeight: 20
                            radius: 10
                            color: notifsCard.radioOn
                                ? (notifsCard.isBt ? "#b4befe" : "#89b4fa")
                                : "#28ffffff"

                            Behavior on color { ColorAnimation { duration: 180 } }

                            Rectangle {
                                width: 14
                                height: 14
                                radius: 7
                                y: 3
                                x: notifsCard.radioOn ? 19 : 3
                                color: "#ffffffff"

                                Behavior on x {
                                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (notifsCard.isBt) {
                                        const willEnable = !SystemState.btEnabled;
                                        if (!willEnable) {
                                            btScanTimeout.stop();
                                            SystemState.setBtDiscovering(false);
                                        } else {
                                            btScanTimeout.restart();
                                        }
                                        SystemState.toggleBluetooth();
                                    } else {
                                        const willEnable = !SystemState.wifiEnabled;
                                        SystemState.toggleWifi();
                                        if (!willEnable) {
                                            root.pendingWifiNet = null;
                                            SystemState.setWifiScanning(false);
                                        }
                                    }
                                }
                            }
                        }

                        // Close connectivity view button (×) -> back to Notifications
                        Rectangle {
                            width: 22
                            height: 22
                            radius: 11
                            color: closeConnMouse.containsMouse ? "#28ffffff" : "#14ffffff"

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: closeConnMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 13
                                font.weight: Font.Bold
                            }

                            MouseArea {
                                id: closeConnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.resetRightPanel()
                            }
                        }
                    }

                    // Sound Output Header Layer
                    RowLayout {
                        id: soundHeaderRow
                        anchors.fill: parent
                        spacing: 7
                        opacity: notifsCard.inSound ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: notifsCard.inSound

                        Behavior on opacity {
                            NumberAnimation {
                                duration: notifsCard.inSound ? 150 : 90
                                easing.type: notifsCard.inSound ? Easing.OutQuart : Easing.OutQuad
                            }
                        }

                        Rectangle {
                            Layout.minimumWidth: 22
                            Layout.preferredWidth: 22
                            Layout.maximumWidth: 22
                            Layout.minimumHeight: 22
                            Layout.preferredHeight: 22
                            Layout.maximumHeight: 22
                            radius: 11
                            color: "#3089dceb"

                            Text {
                                anchors.centerIn: parent
                                text: "󰋋"
                                color: Theme.cyan
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                        }

                        Text {
                            text: "Sound Output"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Bold
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: sndRefreshTxt.implicitWidth + 12
                            implicitHeight: 20
                            radius: 6
                            color: sndRefreshMouse.containsMouse ? Theme.glassPillHover : "#18ffffff"

                            Text {
                                id: sndRefreshTxt
                                anchors.centerIn: parent
                                text: "󰑐 Refresh"
                                color: Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 9
                            }

                            MouseArea {
                                id: sndRefreshMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: SystemState.refreshAudioSinks()
                            }
                        }

                        Rectangle {
                            width: 22
                            height: 22
                            radius: 11
                            color: closeSoundMouse.containsMouse ? "#28ffffff" : "#14ffffff"

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: closeSoundMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 13
                                font.weight: Font.Bold
                            }

                            MouseArea {
                                id: closeSoundMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.resetRightPanel()
                            }
                        }
                    }

                    // Display Cast Mode Header Layer
                    RowLayout {
                        id: displayHeaderRow
                        anchors.fill: parent
                        spacing: 7
                        opacity: notifsCard.inDisplay ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: notifsCard.inDisplay

                        Behavior on opacity {
                            NumberAnimation {
                                duration: notifsCard.inDisplay ? 150 : 90
                                easing.type: notifsCard.inDisplay ? Easing.OutQuart : Easing.OutQuad
                            }
                        }

                        Rectangle {
                            Layout.minimumWidth: 22
                            Layout.preferredWidth: 22
                            Layout.maximumWidth: 22
                            Layout.minimumHeight: 22
                            Layout.preferredHeight: 22
                            Layout.maximumHeight: 22
                            radius: 11
                            color: "#30cba6f7"

                            Text {
                                anchors.centerIn: parent
                                text: "󰍹"
                                color: "#cba6f7"
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                        }

                        Text {
                            text: "Display Cast"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Bold
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: dspRefreshTxt.implicitWidth + 12
                            implicitHeight: 20
                            radius: 6
                            color: dspRefreshMouse.containsMouse ? Theme.glassPillHover : "#18ffffff"

                            Text {
                                id: dspRefreshTxt
                                anchors.centerIn: parent
                                text: "󰑐 Detect"
                                color: Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 9
                            }

                            MouseArea {
                                id: dspRefreshMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: SystemState.refreshDisplays()
                            }
                        }

                        Rectangle {
                            width: 22
                            height: 22
                            radius: 11
                            color: closeDispMouse.containsMouse ? "#28ffffff" : "#14ffffff"

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: closeDispMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 13
                                font.weight: Font.Bold
                            }

                            MouseArea {
                                id: closeDispMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.resetRightPanel()
                            }
                        }
                    }
                }

                // Divider + animated scanning shimmer bar
                Rectangle {
                    id: notifsDivider
                    anchors.top: notifsHeader.bottom
                    anchors.topMargin: 5
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    height: (notifsCard.inConnectivity && notifsCard.isScanning) ? 2 : 1
                    opacity: notifsCard.inConnectivity ? 1.0 : 0.0
                    clip: true
                    color: "#16ffffff"

                    Behavior on opacity { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
                    Behavior on height { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                    Rectangle {
                        id: scanShimmer
                        visible: notifsCard.inConnectivity && notifsCard.radioOn && notifsCard.isScanning
                        width: Math.max(40, notifsDivider.width * 0.42)
                        height: parent.height
                        x: -width

                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: "transparent" }
                            GradientStop { position: 0.5; color: notifsCard.isBt ? "#b4befe" : "#89b4fa" }
                            GradientStop { position: 1.0; color: "transparent" }
                        }

                        NumberAnimation on x {
                            from: -scanShimmer.width
                            to: notifsDivider.width
                            duration: 1150
                            loops: Animation.Infinite
                            easing.type: Easing.InOutSine
                            running: scanShimmer.visible && IslandState.open
                        }
                    }
                }

                Item {
                    anchors.top: notifsDivider.bottom
                    anchors.topMargin: 5
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    clip: true

                    // ---- Notifications & Pending AGY Approvals / Questions Body ----
                    Item {
                        id: notifsBody
                        readonly property bool active: root.rightPanelMode === "" && !rightCol.isNotifsCompact
                        anchors.fill: parent
                        opacity: active ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: active

                        Behavior on opacity {
                            NumberAnimation {
                                duration: notifsBody.active ? 150 : 90
                                easing.type: notifsBody.active ? Easing.OutQuart : Easing.OutQuad
                            }
                        }

                        Flickable {
                            anchors.fill: parent
                            contentHeight: notifsCol.implicitHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            visible: NotifService.count > 0 || root.pendingApprovalsList.length > 0 || root.pendingQuestionsList.length > 0

                            ColumnLayout {
                                id: notifsCol
                                width: parent.width
                                spacing: 7

                                // Pending CLI/App Approvals (unified Mocha frosted glass + semantic left accent bar)
                                Repeater {
                                    model: root.pendingApprovalsList

                                    delegate: Rectangle {
                                        id: apprRow
                                        required property var modelData
                                        readonly property string rLvl: (modelData && modelData.risk && modelData.risk.level) ? String(modelData.risk.level).toLowerCase() : "medium"
                                        readonly property bool isHost: root.isApprovalBypassSandbox(modelData)
                                        readonly property color rCol: (isHost || rLvl === "critical" || rLvl === "high") ? Theme.red : (rLvl === "medium" ? Theme.yellow : Theme.accent)
                                        readonly property color rTint: (isHost || rLvl === "critical" || rLvl === "high") ? "#22f38ba8" : (rLvl === "medium" ? "#22f9e2af" : "#2289b4fa")

                                        Layout.fillWidth: true
                                        implicitHeight: apprCol.implicitHeight + 16
                                        radius: 10
                                        clip: true
                                        color: "#12ffffff"
                                        border.width: 1
                                        border.color: "#14ffffff"

                                        // Signature 3px semantic left accent pill
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.leftMargin: 5
                                            anchors.top: parent.top
                                            anchors.topMargin: 8
                                            anchors.bottom: parent.bottom
                                            anchors.bottomMargin: 8
                                            width: 3
                                            radius: 1.5
                                            color: apprRow.isHost ? Theme.red : apprRow.rCol
                                        }

                                        ColumnLayout {
                                            id: apprCol
                                            anchors.top: parent.top
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.topMargin: 8
                                            anchors.leftMargin: 14
                                            anchors.rightMargin: 9
                                            spacing: 6

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 6

                                                Rectangle {
                                                    width: 22
                                                    height: 22
                                                    radius: 6
                                                    color: apprRow.rTint

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: apprRow.isHost ? "󰒃" : "󰆍"
                                                        color: apprRow.rCol
                                                        font.family: Theme.fontIcon
                                                        font.pixelSize: 11
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    spacing: 4

                                                    Text {
                                                        text: String(apprRow.modelData.toolName || "Tool")
                                                        color: Theme.textPrimary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        text: "· " + String(apprRow.modelData.workspaceName || "CLI")
                                                        color: Theme.textSubtext0
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                        font.weight: Font.Medium
                                                        elide: Text.ElideRight
                                                    }
                                                }

                                                Rectangle {
                                                    implicitWidth: rBadgeTxt.implicitWidth + 10
                                                    implicitHeight: 17
                                                    radius: 5
                                                    color: apprRow.rTint

                                                    Text {
                                                        id: rBadgeTxt
                                                        anchors.centerIn: parent
                                                        text: apprRow.isHost ? "HOST" : apprRow.rLvl.toUpperCase()
                                                        color: apprRow.rCol
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 9
                                                        font.weight: Font.Bold
                                                    }
                                                }
                                            }

                                            // Recessed command/file well
                                            Rectangle {
                                                Layout.fillWidth: true
                                                implicitHeight: apprCmdTxt.implicitHeight + 12
                                                radius: 7
                                                color: "#3811111b"
                                                border.width: 1
                                                border.color: "#12ffffff"
                                                clip: true

                                                Text {
                                                    id: apprCmdTxt
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    anchors.leftMargin: 8
                                                    anchors.rightMargin: 8
                                                    text: String(apprRow.modelData.commandLine || apprRow.modelData.targetFile || "Requires approval")
                                                    color: "#d8cdd6f4"
                                                    font.family: Theme.fontIcon
                                                    font.pixelSize: 10
                                                    wrapMode: Text.WrapAnywhere
                                                    maximumLineCount: 3
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                Layout.fillHeight: false
                                                spacing: 6

                                                Rectangle {
                                                    Layout.fillWidth: true
                                                    Layout.preferredWidth: 1
                                                    implicitHeight: 24
                                                    radius: 7
                                                    color: aOkMouse.containsMouse ? "#3ea6e3a1" : "#22a6e3a1"

                                                    Behavior on color { ColorAnimation { duration: 110 } }

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: "✓ Approve"
                                                        color: Theme.green
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                        font.weight: Font.DemiBold
                                                    }
                                                    MouseArea {
                                                        id: aOkMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: SearchService.approveRequest(apprRow.modelData)
                                                    }
                                                }

                                                Rectangle {
                                                    Layout.fillWidth: true
                                                    Layout.preferredWidth: 1
                                                    implicitHeight: 24
                                                    radius: 7
                                                    color: aDenyMouse.containsMouse ? "#3ef38ba8" : "#22f38ba8"

                                                    Behavior on color { ColorAnimation { duration: 110 } }

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: "× Deny"
                                                        color: Theme.red
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                        font.weight: Font.DemiBold
                                                    }
                                                    MouseArea {
                                                        id: aDenyMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: SearchService.denyRequest(apprRow.modelData)
                                                    }
                                                }

                                                Rectangle {
                                                    Layout.fillWidth: true
                                                    Layout.preferredWidth: 1
                                                    implicitHeight: 24
                                                    radius: 7
                                                    color: aGotoMouse.containsMouse ? "#2cffffff" : "#16ffffff"

                                                    Behavior on color { ColorAnimation { duration: 110 } }

                                                    Text {
                                                        anchors.centerIn: parent
                                                        width: Math.min(implicitWidth, parent.width - 8)
                                                        horizontalAlignment: Text.AlignHCenter
                                                        text: "↗ " + (SearchService.approvalSourceLabel(apprRow.modelData) || "CLI")
                                                        color: aGotoMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                        font.weight: Font.Medium
                                                        elide: Text.ElideRight
                                                    }
                                                    MouseArea {
                                                        id: aGotoMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: SearchService.goToApprovalSource(apprRow.modelData)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Pending CLI/App Questions (same Mocha frosted glass shell + blue left accent bar)
                                Repeater {
                                    model: root.pendingQuestionsList

                                    delegate: Rectangle {
                                        id: qCard
                                        required property var modelData
                                        readonly property var firstQ: (qCard.modelData && Array.isArray(qCard.modelData.questions) && qCard.modelData.questions.length > 0)
                                            ? qCard.modelData.questions[0]
                                            : null
                                        readonly property var qOpts: (firstQ && Array.isArray(firstQ.options)) ? firstQ.options : []

                                        Layout.fillWidth: true
                                        implicitHeight: qCardCol.implicitHeight + 16
                                        radius: 10
                                        clip: true
                                        color: "#12ffffff"
                                        border.width: 1
                                        border.color: "#14ffffff"

                                        // Signature 3px accent left pill
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.leftMargin: 5
                                            anchors.top: parent.top
                                            anchors.topMargin: 8
                                            anchors.bottom: parent.bottom
                                            anchors.bottomMargin: 8
                                            width: 3
                                            radius: 1.5
                                            color: Theme.accent
                                        }

                                        ColumnLayout {
                                            id: qCardCol
                                            anchors.top: parent.top
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.topMargin: 8
                                            anchors.leftMargin: 14
                                            anchors.rightMargin: 9
                                            spacing: 6

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 6

                                                Rectangle {
                                                    width: 22
                                                    height: 22
                                                    radius: 6
                                                    color: "#2289b4fa"

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: "󰋗"
                                                        color: Theme.accent
                                                        font.family: Theme.fontIcon
                                                        font.pixelSize: 12
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    spacing: 4

                                                    Text {
                                                        text: "Question"
                                                        color: Theme.textPrimary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
                                                    }

                                                    Text {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        text: "· " + String((qCard.modelData && qCard.modelData.workspaceName) || "CLI")
                                                        color: Theme.textSubtext0
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                        font.weight: Font.Medium
                                                        elide: Text.ElideRight
                                                    }
                                                }

                                                Rectangle {
                                                    implicitWidth: qBadgeTxt.implicitWidth + 10
                                                    implicitHeight: 17
                                                    radius: 5
                                                    color: "#2289b4fa"

                                                    Text {
                                                        id: qBadgeTxt
                                                        anchors.centerIn: parent
                                                        text: "ASK"
                                                        color: Theme.accent
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 9
                                                        font.weight: Font.Bold
                                                    }
                                                }
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                text: qCard.firstQ ? String(qCard.firstQ.question || "Agent question") : "Agent question"
                                                color: Theme.textSecondary
                                                font.family: Theme.fontUI
                                                font.pixelSize: 10
                                                wrapMode: Text.WordWrap
                                                maximumLineCount: 2
                                                elide: Text.ElideRight
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                visible: qCard.qOpts.length > 0
                                                spacing: 4

                                                Repeater {
                                                    model: qCard.qOpts.slice(0, 4)

                                                    delegate: Rectangle {
                                                        id: qOpt
                                                        required property var modelData
                                                        required property int index
                                                        Layout.fillWidth: true
                                                        implicitHeight: qOptRow.implicitHeight + 10
                                                        radius: 7
                                                        color: qOptMouse.containsMouse ? "#2689b4fa" : "#3411111b"
                                                        border.width: 1
                                                        border.color: qOptMouse.containsMouse ? "#5589b4fa" : "#12ffffff"

                                                        Behavior on color { ColorAnimation { duration: 110 } }
                                                        Behavior on border.color { ColorAnimation { duration: 110 } }

                                                        RowLayout {
                                                            id: qOptRow
                                                            anchors.left: parent.left
                                                            anchors.right: parent.right
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            anchors.leftMargin: 6
                                                            anchors.rightMargin: 8
                                                            spacing: 6

                                                            Rectangle {
                                                                width: 16
                                                                height: 16
                                                                radius: 4
                                                                color: qOptMouse.containsMouse ? "#3889b4fa" : "#18ffffff"

                                                                Text {
                                                                    anchors.centerIn: parent
                                                                    text: String(qOpt.index + 1)
                                                                    color: Theme.accent
                                                                    font.family: Theme.fontUI
                                                                    font.pixelSize: 9
                                                                    font.weight: Font.Bold
                                                                }
                                                            }

                                                            Text {
                                                                Layout.fillWidth: true
                                                                text: String(qOpt.modelData || "")
                                                                color: qOptMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                                                font.family: Theme.fontUI
                                                                font.pixelSize: 10
                                                                font.weight: Font.Medium
                                                                elide: Text.ElideRight
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: qOptMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: NovaDaemon.resolveQuestion(qCard.modelData.id, [String(qOpt.modelData || "")], false, false)
                                                        }
                                                    }
                                                }
                                            }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 6

                                                Rectangle {
                                                    implicitWidth: qCardCliTxt.implicitWidth + 14
                                                    implicitHeight: 24
                                                    radius: 7
                                                    color: qCardCliMouse.containsMouse ? "#2cffffff" : "#16ffffff"

                                                    Behavior on color { ColorAnimation { duration: 110 } }

                                                    Text {
                                                        id: qCardCliTxt
                                                        anchors.centerIn: parent
                                                        text: "↗ In CLI"
                                                        color: qCardCliMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                        font.weight: Font.Medium
                                                    }
                                                    MouseArea {
                                                        id: qCardCliMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: NovaDaemon.resolveQuestion(qCard.modelData.id, [], false, true)
                                                    }
                                                }

                                                Item { Layout.fillWidth: true }

                                                Rectangle {
                                                    implicitWidth: qCardSkipTxt.implicitWidth + 14
                                                    implicitHeight: 24
                                                    radius: 7
                                                    color: qCardSkipMouse.containsMouse ? "#2ef9e2af" : "#14ffffff"

                                                    Behavior on color { ColorAnimation { duration: 110 } }

                                                    Text {
                                                        id: qCardSkipTxt
                                                        anchors.centerIn: parent
                                                        text: "Skip"
                                                        color: qCardSkipMouse.containsMouse ? Theme.yellow : Theme.textMuted
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                        font.weight: Font.Medium
                                                    }
                                                    MouseArea {
                                                        id: qCardSkipMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: NovaDaemon.resolveQuestion(qCard.modelData.id, [], true, false)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Desktop Notifications (same Mocha frosted glass shell + semantic left accent bar)
                                Repeater {
                                    model: NotifService.notifications

                                    delegate: Rectangle {
                                        id: nCard
                                        required property var modelData
                                        readonly property string resolvedIcon: (modelData && modelData.appIcon) ? Quickshell.iconPath(modelData.appIcon, true) : ""
                                        readonly property bool isCritical: !!(modelData && modelData.urgency === NotificationUrgency.Critical)

                                        Layout.fillWidth: true
                                        implicitHeight: nCol.implicitHeight + 16
                                        radius: 10
                                        clip: true
                                        color: "#12ffffff"
                                        border.width: 1
                                        border.color: "#14ffffff"

                                        // Signature 3px semantic left accent pill
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.leftMargin: 5
                                            anchors.top: parent.top
                                            anchors.topMargin: 8
                                            anchors.bottom: parent.bottom
                                            anchors.bottomMargin: 8
                                            width: 3
                                            radius: 1.5
                                            color: nCard.isCritical ? Theme.red : Theme.accent
                                        }

                                        ColumnLayout {
                                            id: nCol
                                            anchors.top: parent.top
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.topMargin: 8
                                            anchors.leftMargin: 14
                                            anchors.rightMargin: 9
                                            spacing: 6

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 7

                                                Rectangle {
                                                    Layout.alignment: Qt.AlignTop
                                                    width: 22
                                                    height: 22
                                                    radius: 6
                                                    color: nCard.isCritical ? "#22f38ba8" : "#18ffffff"

                                                    IconImage {
                                                        anchors.centerIn: parent
                                                        width: 14
                                                        height: 14
                                                        visible: nCard.resolvedIcon.length > 0
                                                        source: nCard.resolvedIcon
                                                    }

                                                    Text {
                                                        anchors.centerIn: parent
                                                        visible: nCard.resolvedIcon.length === 0
                                                        text: "󰂚"
                                                        color: nCard.isCritical ? Theme.red : Theme.accent
                                                        font.family: Theme.fontIcon
                                                        font.pixelSize: 12
                                                    }
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    spacing: 1

                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: String(nCard.modelData.summary || nCard.modelData.appName || "Notification")
                                                        color: Theme.textPrimary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
                                                        maximumLineCount: 1
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        Layout.fillWidth: true
                                                        visible: !!(nCard.modelData.appName && nCard.modelData.summary)
                                                        text: String(nCard.modelData.appName || "")
                                                        color: Theme.textSubtext0
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 9
                                                        font.weight: Font.Medium
                                                        maximumLineCount: 1
                                                        elide: Text.ElideRight
                                                    }
                                                }

                                                Rectangle {
                                                    Layout.alignment: Qt.AlignTop
                                                    implicitWidth: 20
                                                    implicitHeight: 20
                                                    radius: 6
                                                    color: nCloseMouse.containsMouse ? "#2ef38ba8" : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 110 } }

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: "×"
                                                        color: nCloseMouse.containsMouse ? Theme.red : Theme.textMuted
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 12
                                                    }
                                                    MouseArea {
                                                        id: nCloseMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: NotifService.dismiss(nCard.modelData)
                                                    }
                                                }
                                            }

                                            Text {
                                                visible: !!(nCard.modelData.body && nCard.modelData.body.length > 0)
                                                Layout.fillWidth: true
                                                wrapMode: Text.WordWrap
                                                maximumLineCount: 3
                                                elide: Text.ElideRight
                                                text: nCard.modelData.body || ""
                                                color: "#cccdd6f4"
                                                font.family: Theme.fontUI
                                                font.pixelSize: 10
                                            }

                                            Flow {
                                                Layout.fillWidth: true
                                                spacing: 5
                                                visible: !!(nCard.modelData.actions && nCard.modelData.actions.length > 0)
                                                Repeater {
                                                    model: (nCard.modelData && nCard.modelData.actions) ? nCard.modelData.actions : []
                                                    delegate: Rectangle {
                                                        required property var modelData
                                                        implicitWidth: actTxt.implicitWidth + 14
                                                        implicitHeight: 24
                                                        radius: 7
                                                        color: actMouse.containsMouse ? "#3689b4fa" : "#2089b4fa"

                                                        Behavior on color { ColorAnimation { duration: 110 } }

                                                        Text {
                                                            id: actTxt
                                                            anchors.centerIn: parent
                                                            text: modelData.text || "Open"
                                                            color: Theme.accent
                                                            font.family: Theme.fontUI
                                                            font.pixelSize: 10
                                                            font.weight: Font.DemiBold
                                                        }
                                                        MouseArea {
                                                            id: actMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                modelData.invoke();
                                                                NotifService.dismiss(nCard.modelData);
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

                        // Empty Inbox State (hidden when notifsCard shrinks to slim 36px strip)
                        Column {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -19
                            visible: false
                            spacing: 8

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "󰂚"
                                color: "#80ffffff"
                                font.family: Theme.fontIcon
                                font.pixelSize: 26
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "All caught up"
                                color: Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                        }
                    }

                    Item {
                        id: wifiBody
                        readonly property bool active: root.rightPanelMode === "wifi"
                        anchors.fill: parent
                        opacity: active ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: active

                        Behavior on opacity {
                            NumberAnimation {
                                duration: wifiBody.active ? 150 : 90
                                easing.type: wifiBody.active ? Easing.OutQuart : Easing.OutQuad
                            }
                        }

                        Column {
                            anchors.centerIn: parent
                            visible: !SystemState.wifiEnabled
                            spacing: 10

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Wi-Fi is turned off"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                implicitWidth: turnOnWifiTxt.implicitWidth + 18
                                implicitHeight: 26
                                radius: 7
                                color: turnOnWifiMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill

                                Text {
                                    id: turnOnWifiTxt
                                    anchors.centerIn: parent
                                    text: "Turn On Wi-Fi"
                                    color: Theme.accent
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: turnOnWifiMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        SystemState.toggleWifi();
                                    }
                                }
                            }
                        }

                        Rectangle {
                            id: wifiErrBanner
                            readonly property string errorText: root.wifiStatusError.length > 0 ? root.wifiStatusError : SystemState.wifiStatusError
                            readonly property bool shown: SystemState.wifiEnabled && errorText.length > 0
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            height: wifiErrBanner.shown ? 22 : 0
                            visible: height > 0
                            radius: 6
                            color: "#26f38ba8"

                            Text {
                                anchors.centerIn: parent
                                width: parent.width - 12
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: wifiErrBanner.errorText
                                color: Theme.red
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }
                        }

                        Rectangle {
                            id: wifiPwdBar
                            readonly property bool shown: SystemState.wifiEnabled && root.pendingWifiNet !== null
                            anchors.top: wifiErrBanner.bottom
                            anchors.topMargin: wifiErrBanner.shown ? 6 : 0
                            anchors.left: parent.left
                            anchors.right: parent.right
                            height: wifiPwdBar.shown ? 58 : 0
                            opacity: wifiPwdBar.shown ? 1.0 : 0.0
                            visible: height > 1
                            clip: true
                            radius: 8
                            color: "#2211111b"

                            Behavior on height {
                                NumberAnimation {
                                    duration: 210
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                                }
                            }
                            Behavior on opacity {
                                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 7
                                spacing: 4

                                Text {
                                    Layout.fillWidth: true
                                    text: root.pendingWifiNet ? ("Password for " + root.pendingWifiNet.name) : ""
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: false
                                    Layout.minimumHeight: 26
                                    Layout.preferredHeight: 26
                                    Layout.maximumHeight: 26
                                    spacing: 6

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 26
                                        radius: 6
                                        color: "#281e1e2e"

                                        TextInput {
                                            id: wifiPwdInput
                                            anchors.fill: parent
                                            anchors.leftMargin: 8
                                            anchors.rightMargin: 26
                                            verticalAlignment: TextInput.AlignVCenter
                                            color: Theme.textPrimary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            echoMode: root.showWifiPassword ? TextInput.Normal : TextInput.Password
                                            selectByMouse: true
                                            clip: true
                                            onActiveFocusChanged: {
                                                if (activeFocus) IslandState.navZone = "content";
                                            }
                                            onAccepted: root.submitWifiPassword()
                                            Keys.onEscapePressed: event => {
                                                root.cancelWifiPassword();
                                                event.accepted = true;
                                            }
                                        }

                                        Text {
                                            visible: wifiPwdInput.text.length === 0
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.left: parent.left
                                            anchors.leftMargin: 8
                                            text: "Enter password…"
                                            color: Theme.textMuted
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                        }

                                        Rectangle {
                                            anchors.right: parent.right
                                            anchors.rightMargin: 3
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 20
                                            height: 20
                                            radius: 4
                                            color: eyePwdMouse.containsMouse ? "#1effffff" : "transparent"

                                            Text {
                                                anchors.centerIn: parent
                                                text: root.showWifiPassword ? "󰈉" : "󰈈"
                                                color: Theme.textMuted
                                                font.family: Theme.fontIcon
                                                font.pixelSize: 12
                                            }

                                            MouseArea {
                                                id: eyePwdMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.showWifiPassword = !root.showWifiPassword
                                            }
                                        }
                                    }

                                    Rectangle {
                                        implicitWidth: joinTxt.implicitWidth + 12
                                        Layout.preferredHeight: 26
                                        radius: 6
                                        color: joinMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill

                                        Text {
                                            id: joinTxt
                                            anchors.centerIn: parent
                                            text: "Join"
                                            color: Theme.accent
                                            font.family: Theme.fontUI
                                            font.pixelSize: 10
                                            font.weight: Font.DemiBold
                                        }

                                        MouseArea {
                                            id: joinMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.submitWifiPassword()
                                        }
                                    }

                                    Rectangle {
                                        implicitWidth: cancelPwdTxt.implicitWidth + 10
                                        Layout.preferredHeight: 26
                                        radius: 6
                                        color: cancelPwdMouse.containsMouse ? "#28ffffff" : "transparent"

                                        Text {
                                            id: cancelPwdTxt
                                            anchors.centerIn: parent
                                            text: "×"
                                            color: Theme.textMuted
                                            font.family: Theme.fontUI
                                            font.pixelSize: 13
                                        }

                                        MouseArea {
                                            id: cancelPwdMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.cancelWifiPassword()
                                        }
                                    }
                                }
                            }
                        }

                        ListView {
                            id: wifiList
                            visible: SystemState.wifiEnabled
                            anchors.top: wifiPwdBar.bottom
                            anchors.topMargin: (wifiPwdBar.height > 1 || wifiErrBanner.shown) ? 6 : 0
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            anchors.right: parent.right
                            spacing: 4
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: SystemState.wifiNetworks

                            add: Transition {
                                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 150; easing.type: Easing.OutQuart }
                            }
                            remove: Transition {
                                NumberAnimation { property: "opacity"; to: 0; duration: 90; easing.type: Easing.OutQuad }
                            }

                            delegate: Rectangle {
                                id: wifiRow
                                required property var modelData
                                readonly property bool isConnected: !!(wifiRow.modelData && wifiRow.modelData.connected)
                                readonly property bool isHelperBusy: SystemState.wifiBusySsid !== "" && SystemState.wifiBusySsid === String((wifiRow.modelData && wifiRow.modelData.name) || "")
                                readonly property bool isChanging: !!(wifiRow.modelData && wifiRow.modelData.stateChanging) || wifiRow.isHelperBusy
                                readonly property bool isKnown: !!(wifiRow.modelData && wifiRow.modelData.known)
                                readonly property bool isSecured: SystemState.wifiIsSecured(wifiRow.modelData)
                                readonly property int sigPct: SystemState.wifiSignalPercent(wifiRow.modelData)

                                width: wifiList.width
                                height: 38
                                radius: 8
                                color: wifiRow.isConnected
                                    ? (wifiRowMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                                    : (wifiRowMouse.containsMouse ? Theme.glassPillHover : "#12ffffff")

                                MouseArea {
                                    id: wifiRowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.activateWifiNetwork(wifiRow.modelData)
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 9
                                    anchors.rightMargin: 7
                                    spacing: 8

                                    Text {
                                        Layout.minimumWidth: 16
                                        Layout.preferredWidth: 16
                                        Layout.maximumWidth: 16
                                        horizontalAlignment: Text.AlignHCenter
                                        text: SystemState.wifiSignalIcon(wifiRow.modelData)
                                        color: wifiRow.isConnected ? Theme.accent : Theme.textSecondary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 13
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 0

                                        Text {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            text: String((wifiRow.modelData && wifiRow.modelData.name) || "Network")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            font.weight: wifiRow.isConnected ? Font.DemiBold : Font.Normal
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: {
                                                if (wifiRow.isHelperBusy && SystemState.wifiBusyAction.length > 0) return SystemState.wifiBusyAction;
                                                if (wifiRow.isChanging) return wifiRow.isConnected ? "Disconnecting…" : "Connecting…";
                                                if (wifiRow.isConnected) return "Connected · " + wifiRow.sigPct + "%";
                                                const parts = [];
                                                if (wifiRow.isKnown) parts.push("Saved");
                                                parts.push(SystemState.wifiSecurityLabel(wifiRow.modelData));
                                                parts.push(wifiRow.sigPct + "%");
                                                return parts.join(" · ");
                                            }
                                            color: wifiRow.isConnected ? Theme.green : Theme.textMuted
                                            font.family: Theme.fontUI
                                            font.pixelSize: 9
                                        }
                                    }

                                    // Fixed-width trailing controls so lock, forget, and action align vertically across all rows
                                    RowLayout {
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 6

                                        // Lock icon column (always reserves 14px)
                                        Text {
                                            Layout.minimumWidth: 14
                                            Layout.preferredWidth: 14
                                            Layout.maximumWidth: 14
                                            horizontalAlignment: Text.AlignHCenter
                                            text: "󰌾"
                                            opacity: wifiRow.isSecured ? 1.0 : 0.0
                                            color: Theme.textMuted
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 10
                                        }

                                        // Forget saved Wi-Fi profile slot (always reserves 20px)
                                        Rectangle {
                                            readonly property bool canForget: wifiRow.isKnown && !wifiRow.isConnected && !wifiRow.isChanging
                                            opacity: canForget ? 1.0 : 0.0
                                            enabled: canForget
                                            Layout.minimumWidth: 20
                                            Layout.preferredWidth: 20
                                            Layout.maximumWidth: 20
                                            Layout.minimumHeight: 20
                                            Layout.preferredHeight: 20
                                            Layout.maximumHeight: 20
                                            radius: 5
                                            color: wifiForgetMouse.containsMouse ? "#32f38ba8" : "#12ffffff"

                                            Text {
                                                anchors.centerIn: parent
                                                text: "×"
                                                color: wifiForgetMouse.containsMouse ? Theme.red : Theme.textMuted
                                                font.family: Theme.fontUI
                                                font.pixelSize: 11
                                                font.weight: Font.Bold
                                            }

                                            MouseArea {
                                                id: wifiForgetMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: SystemState.wifiForgetNet(wifiRow.modelData)
                                            }
                                        }

                                        // Action button (fixed 64px wide for Disconnect / Connect)
                                        Rectangle {
                                            Layout.minimumWidth: 64
                                            Layout.preferredWidth: 64
                                            Layout.maximumWidth: 64
                                            implicitHeight: 22
                                            radius: 6
                                            color: wifiRow.isConnected
                                                ? (wifiActMouse.containsMouse ? "#3ef38ba8" : "#22f38ba8")
                                                : (wifiActMouse.containsMouse ? Theme.islandPillHover : "#1effffff")

                                            Text {
                                                id: wifiActTxt
                                                anchors.centerIn: parent
                                                text: wifiRow.isChanging ? "…" : (wifiRow.isConnected ? "Disconnect" : "Connect")
                                                color: wifiRow.isConnected ? Theme.red : Theme.accent
                                                font.family: Theme.fontUI
                                                font.pixelSize: 9
                                                font.weight: Font.Medium
                                            }

                                            MouseArea {
                                                id: wifiActMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.activateWifiNetwork(wifiRow.modelData)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: SystemState.wifiEnabled && SystemState.wifiNetworks.length === 0
                            text: SystemState.wifiScanning ? "Scanning for networks…" : "No Wi-Fi networks found"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }


                    // ---- Bluetooth Body ----
                    Item {
                        id: btBody
                        readonly property bool active: root.rightPanelMode === "bluetooth"
                        anchors.fill: parent
                        opacity: active ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: active

                        Behavior on opacity {
                            NumberAnimation {
                                duration: btBody.active ? 150 : 90
                                easing.type: btBody.active ? Easing.OutQuart : Easing.OutQuad
                            }
                        }

                        Column {
                            anchors.centerIn: parent
                            visible: !SystemState.btEnabled
                            spacing: 10

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Bluetooth is turned off"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                implicitWidth: turnOnBtTxt.implicitWidth + 18
                                implicitHeight: 26
                                radius: 7
                                color: turnOnBtMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill

                                Text {
                                    id: turnOnBtTxt
                                    anchors.centerIn: parent
                                    text: "Turn On Bluetooth"
                                    color: "#b4befe"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: turnOnBtMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        btScanTimeout.restart();
                                        SystemState.toggleBluetooth();
                                    }
                                }
                            }
                        }

                        Rectangle {
                            id: btErrBanner
                            readonly property bool shown: SystemState.btEnabled && SystemState.btStatusError.length > 0
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            height: btErrBanner.shown ? 22 : 0
                            visible: height > 0
                            radius: 6
                            color: "#26f38ba8"

                            Text {
                                anchors.centerIn: parent
                                width: parent.width - 12
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: SystemState.btStatusError
                                color: Theme.red
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }
                        }

                        ListView {
                            id: btList
                            visible: SystemState.btEnabled
                            anchors.top: btErrBanner.bottom
                            anchors.topMargin: btErrBanner.shown ? 6 : 0
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            anchors.right: parent.right
                            spacing: 4
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: SystemState.btDevices

                            add: Transition {
                                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 150; easing.type: Easing.OutQuart }
                            }
                            remove: Transition {
                                NumberAnimation { property: "opacity"; to: 0; duration: 90; easing.type: Easing.OutQuad }
                            }

                            footer: Item {
                                width: btList.width
                                height: (SystemState.btDiscovering && SystemState.btDevices.length > 0) ? 26 : 0
                                visible: height > 0

                                Text {
                                    anchors.centerIn: parent
                                    text: "Scanning for nearby devices…"
                                    color: "#b4befe"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                    opacity: 0.85
                                }
                            }

                            delegate: Rectangle {
                                id: btRow
                                required property var modelData
                                readonly property bool isConnected: !!(btRow.modelData && btRow.modelData.connected)
                                readonly property bool isPaired: !!(btRow.modelData && (btRow.modelData.paired || btRow.modelData.bonded))
                                readonly property bool isPairing: !!(btRow.modelData && btRow.modelData.pairing)
                                readonly property bool isHelperBusy: SystemState.btBusyAddress !== "" && SystemState.btBusyAddress === String((btRow.modelData && btRow.modelData.address) || "")
                                readonly property bool isBusy: btRow.isHelperBusy || btRow.isPairing || (btRow.modelData && (btRow.modelData.state === BluetoothDeviceState.Connecting || btRow.modelData.state === BluetoothDeviceState.Disconnecting))
                                readonly property int batPct: SystemState.btDeviceBattery(btRow.modelData)

                                function triggerBtAction() {
                                    const d = btRow.modelData;
                                    if (!d || btRow.isBusy) return;
                                    if (btRow.isConnected) {
                                        SystemState.btDisconnect(d);
                                    } else if (btRow.isPaired) {
                                        SystemState.btConnect(d);
                                    } else {
                                        btScanTimeout.stop();
                                        SystemState.btPairAndConnect(d);
                                    }
                                }

                                width: btList.width
                                height: 38
                                radius: 8
                                color: btRow.isConnected
                                    ? (btRowMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                                    : (btRowMouse.containsMouse ? Theme.glassPillHover : "#12ffffff")

                                MouseArea {
                                    id: btRowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: btRow.triggerBtAction()
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 9
                                    anchors.rightMargin: 7
                                    spacing: 8

                                    Text {
                                        Layout.minimumWidth: 16
                                        Layout.preferredWidth: 16
                                        Layout.maximumWidth: 16
                                        horizontalAlignment: Text.AlignHCenter
                                        text: SystemState.btDeviceIcon(btRow.modelData)
                                        color: btRow.isConnected ? "#b4befe" : Theme.textSecondary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 14
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 0

                                        Text {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            text: String((btRow.modelData && (btRow.modelData.name || btRow.modelData.deviceName || btRow.modelData.address)) || "Device")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            font.weight: btRow.isConnected ? Font.DemiBold : Font.Normal
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: {
                                                if (btRow.isHelperBusy && SystemState.btBusyAction.length > 0) return SystemState.btBusyAction;
                                                if (btRow.isPairing) return "Pairing…";
                                                if (btRow.modelData && btRow.modelData.state === BluetoothDeviceState.Connecting) return "Connecting…";
                                                if (btRow.modelData && btRow.modelData.state === BluetoothDeviceState.Disconnecting) return "Disconnecting…";
                                                if (btRow.isConnected) return "Connected";
                                                if (btRow.isPaired) return "Paired";
                                                return "Available";
                                            }
                                            color: btRow.isConnected ? Theme.green : Theme.textMuted
                                            font.family: Theme.fontUI
                                            font.pixelSize: 9
                                        }
                                    }

                                    Rectangle {
                                        visible: btRow.batPct >= 0
                                        implicitWidth: btBatTxt.implicitWidth + 8
                                        implicitHeight: 19
                                        radius: 5
                                        color: btRow.batPct <= 20 ? "#24f38ba8" : (btRow.batPct <= 40 ? "#24f9e2af" : "#22a6e3a1")

                                        Text {
                                            id: btBatTxt
                                            anchors.centerIn: parent
                                            text: SystemState.btBatteryIcon(btRow.batPct) + " " + btRow.batPct + "%"
                                            color: btRow.batPct <= 20 ? Theme.red : (btRow.batPct <= 40 ? Theme.yellow : Theme.green)
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 9
                                            font.weight: Font.DemiBold
                                        }
                                    }

                                    // Fixed-width trailing controls so forget and action buttons align vertically
                                    RowLayout {
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 6

                                        // Forget paired Bluetooth device slot (always reserves 20px)
                                        Rectangle {
                                            readonly property bool canForget: btRow.isPaired && !btRow.isBusy
                                            opacity: canForget ? 1.0 : 0.0
                                            enabled: canForget
                                            Layout.minimumWidth: 20
                                            Layout.preferredWidth: 20
                                            Layout.maximumWidth: 20
                                            Layout.minimumHeight: 20
                                            Layout.preferredHeight: 20
                                            Layout.maximumHeight: 20
                                            radius: 5
                                            color: btForgetMouse.containsMouse ? "#32f38ba8" : "#12ffffff"

                                            Text {
                                                anchors.centerIn: parent
                                                text: "×"
                                                color: btForgetMouse.containsMouse ? Theme.red : Theme.textMuted
                                                font.family: Theme.fontUI
                                                font.pixelSize: 11
                                                font.weight: Font.Bold
                                            }

                                            MouseArea {
                                                id: btForgetMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: SystemState.btForget(btRow.modelData)
                                            }
                                        }

                                        // Action button (fixed 64px wide for Disconnect / Connect / Pair)
                                        Rectangle {
                                            Layout.minimumWidth: 64
                                            Layout.preferredWidth: 64
                                            Layout.maximumWidth: 64
                                            implicitHeight: 22
                                            radius: 6
                                            color: btRow.isConnected
                                                ? (btActMouse.containsMouse ? "#3ef38ba8" : "#22f38ba8")
                                                : (btRow.isBusy
                                                    ? "#1cffffff"
                                                    : (btActMouse.containsMouse ? Theme.islandPillHover : "#1effffff"))

                                            Text {
                                                id: btActTxt
                                                anchors.centerIn: parent
                                                text: {
                                                    if (btRow.isBusy) return "…";
                                                    if (btRow.isConnected) return "Disconnect";
                                                    if (btRow.isPaired) return "Connect";
                                                    return "Pair";
                                                }
                                                color: btRow.isConnected ? Theme.red : (btRow.isBusy ? Theme.yellow : "#b4befe")
                                                font.family: Theme.fontUI
                                                font.pixelSize: 9
                                                font.weight: Font.Medium
                                            }

                                            MouseArea {
                                                id: btActMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: btRow.triggerBtAction()
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: SystemState.btEnabled && SystemState.btDevices.length === 0
                            text: SystemState.btDiscovering ? "Scanning for nearby devices…" : "No devices found — click Scan"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }

                    // Native PipeWire Audio Output Switcher
                    Item {
                        id: soundBody
                        readonly property bool active: root.rightPanelMode === "sound"
                        anchors.fill: parent
                        opacity: active ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: active

                        Behavior on opacity {
                            NumberAnimation {
                                duration: soundBody.active ? 150 : 90
                                easing.type: soundBody.active ? Easing.OutQuart : Easing.OutQuad
                            }
                        }

                        ListView {
                            id: soundList
                            anchors.fill: parent
                            spacing: 4
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: SystemState.audioSinks

                            delegate: Rectangle {
                                id: sinkRow
                                required property var modelData
                                readonly property bool isActive: sinkRow.modelData && sinkRow.modelData.name === SystemState.defaultSinkName

                                width: soundList.width
                                height: 42
                                radius: 9
                                color: sinkRow.isActive
                                    ? "#2a89dceb"
                                    : (sinkRowMouse.containsMouse ? Theme.glassPillHover : "#12ffffff")
                                border.width: 0

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 9

                                    Text {
                                        Layout.minimumWidth: 16
                                        Layout.preferredWidth: 16
                                        Layout.maximumWidth: 16
                                        horizontalAlignment: Text.AlignHCenter
                                        text: SystemState.audioSinkIcon(sinkRow.modelData)
                                        color: sinkRow.isActive ? Theme.cyan : Theme.textSecondary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 14
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 0

                                        Text {
                                            Layout.fillWidth: true
                                            text: String((sinkRow.modelData && sinkRow.modelData.label) || "Output")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            font.weight: sinkRow.isActive ? Font.Bold : Font.Medium
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: sinkRow.isActive ? "Active output" : String((sinkRow.modelData && sinkRow.modelData.description) || "")
                                            color: sinkRow.isActive ? Theme.cyan : Theme.textMuted
                                            font.family: Theme.fontUI
                                            font.pixelSize: 9
                                            elide: Text.ElideRight
                                        }
                                    }

                                    Text {
                                        visible: sinkRow.isActive
                                        text: "✓"
                                        color: Theme.cyan
                                        font.family: Theme.fontUI
                                        font.pixelSize: 12
                                        font.weight: Font.Bold
                                    }
                                }

                                MouseArea {
                                    id: sinkRowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SystemState.setDefaultAudioSink(sinkRow.modelData.name)
                                }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: SystemState.audioSinks.length === 0
                            text: "No audio outputs found"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }

                    // Native Hyprland Display Cast Mode Switcher
                    Item {
                        id: displayBody
                        readonly property bool active: root.rightPanelMode === "display"
                        anchors.fill: parent
                        opacity: active ? 1.0 : 0.0
                        visible: opacity > 0.01
                        enabled: active

                        Behavior on opacity {
                            NumberAnimation {
                                duration: displayBody.active ? 150 : 90
                                easing.type: displayBody.active ? Easing.OutQuart : Easing.OutQuad
                            }
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 4

                            Text {
                                Layout.fillWidth: true
                                Layout.leftMargin: 2
                                text: SystemState.hasExternalMonitor
                                    ? ("External: " + SystemState.externalMonitorName)
                                    : "Only laptop screen (" + SystemState.internalMonitorName + ") detected"
                                color: SystemState.hasExternalMonitor ? "#cba6f7" : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            Repeater {
                                model: [
                                    { id: "laptop",   icon: "󰌢", title: "Laptop only",   sub: "Use built-in screen only" },
                                    { id: "extend",   icon: "󰍺", title: "Extend",        sub: "External display to the right" },
                                    { id: "mirror",   icon: "󰍹", title: "Mirror",        sub: "Duplicate laptop screen" },
                                    { id: "external", icon: "󰶐", title: "External only", sub: "Turn off built-in screen" }
                                ]

                                delegate: Rectangle {
                                    id: castCard
                                    required property var modelData
                                    readonly property bool needsExt: castCard.modelData.id !== "laptop"
                                    readonly property bool isDisabled: castCard.needsExt && !SystemState.hasExternalMonitor
                                    readonly property bool isSelected: SystemState.displayCastMode === castCard.modelData.id

                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 35
                                    radius: 9
                                    opacity: castCard.isDisabled ? 0.45 : 1.0
                                    color: castCard.isSelected
                                        ? "#2ecba6f7"
                                        : (castMouse.containsMouse && !castCard.isDisabled ? Theme.glassPillHover : "#12ffffff")
                                    border.width: 0

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 10

                                        Text {
                                            Layout.minimumWidth: 18
                                            Layout.preferredWidth: 18
                                            Layout.maximumWidth: 18
                                            horizontalAlignment: Text.AlignHCenter
                                            text: castCard.modelData.icon
                                            color: castCard.isSelected ? "#cba6f7" : Theme.textSecondary
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 15
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            spacing: 0

                                            Text {
                                                Layout.fillWidth: true
                                                text: castCard.modelData.title
                                                color: Theme.textPrimary
                                                font.family: Theme.fontUI
                                                font.pixelSize: 11
                                                font.weight: castCard.isSelected ? Font.Bold : Font.Medium
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                text: castCard.modelData.sub
                                                color: castCard.isSelected ? "#cba6f7" : Theme.textMuted
                                                font.family: Theme.fontUI
                                                font.pixelSize: 9
                                                elide: Text.ElideRight
                                            }
                                        }

                                        Text {
                                            visible: castCard.isSelected
                                            text: "✓"
                                            color: "#cba6f7"
                                            font.family: Theme.fontUI
                                            font.pixelSize: 12
                                            font.weight: Font.Bold
                                        }
                                    }

                                    MouseArea {
                                        id: castMouse
                                        anchors.fill: parent
                                        hoverEnabled: !castCard.isDisabled
                                        enabled: !castCard.isDisabled
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: SystemState.setDisplayCastMode(castCard.modelData.id)
                                    }
                                }
                            }

                            Item { Layout.fillHeight: true }
                        }
                    }

                }
            }
            ClippingRectangle {
                id: mediaCard
                Layout.fillWidth: true
                Layout.minimumHeight: rightCol.targetMediaHeight
                Layout.preferredHeight: rightCol.targetMediaHeight
                Layout.maximumHeight: rightCol.targetMediaHeight
                    radius: 13
                    color: (mediaCard.pl !== null && mediaCard.hasArt && mediaCard.isMonochromeArt) ? "#eb09090e" : Theme.surfaceCard

                    Behavior on Layout.minimumHeight { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                    Behavior on Layout.preferredHeight { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                    Behavior on Layout.maximumHeight { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                    readonly property bool isUltraCompact: height < 80
                    readonly property bool showLyricsArea: height >= 200
                    readonly property bool showFullLyrics: height >= 270
                    readonly property bool showHeroNoLyrics: showFullLyrics && syncedLyrics.length === 0
                    property var syncedLyrics: []
                    property string _lyricsBuf: ""
                    property string _lastLyricsKey: ""

                    readonly property var displayLyrics: {
                        const raw = mediaCard.syncedLyrics;
                        if (!raw || raw.length === 0) return [];
                        const out = [];
                        if (raw[0].t >= 2.0) {
                            out.push({ t: 0.0, text: "♪  ·  ·  ·", isBreak: true });
                        }
                        for (let i = 0; i < raw.length; i++) {
                            const cur = raw[i];
                            const txt = String(cur.text || "").trim();
                            if (!txt) {
                                if (out.length > 0 && !out[out.length - 1].isBreak) {
                                    out.push({ t: cur.t, text: "♪  ·  ·  ·", isBreak: true });
                                }
                                continue;
                            }
                            out.push({ t: cur.t, text: txt, isBreak: false });
                            const next = (i + 1 < raw.length) ? raw[i + 1] : null;
                            if (next && String(next.text || "").trim()) {
                                const gap = next.t - cur.t;
                                // Estimate how long this line is actually sung so slow/long lines don't falsely flip to ♪ · · ·
                                const estSing = Math.max(3.2, Math.min(7.5, txt.length * 0.12 + 2.0));
                                if (gap >= 8.0 && (gap - estSing) >= 4.5) {
                                    out.push({ t: Math.round((cur.t + estSing + 0.8) * 100) / 100, text: "♪  ·  ·  ·", isBreak: true });
                                }
                            }
                        }
                        return out;
                    }

                    readonly property int currentLyricIndex: {
                        const list = mediaCard.displayLyrics;
                        if (!list || list.length === 0) return -1;
                        const pos = mediaCard.trackPos;
                        let idx = 0;
                        // Small 0.12s lead matches the midpoint of the 240ms glide so each line lands on the beat
                        for (let i = 0; i < list.length; i++) {
                            if (list[i].t <= pos + 0.12) idx = i;
                            else break;
                        }
                        return idx;
                    }

                    onShowLyricsAreaChanged: {
                        if (showLyricsArea) snapLyricsToCurrent();
                    }
                    onDisplayLyricsChanged: {
                        snapLyricsToCurrent();
                    }

                    function snapLyricsToCurrent() {
                        lyricResyncTimer.stop();
                        lyricsList.userScrolling = false;
                        lyricsList._needsSnap = true;
                        lyricsList.currentIndex = Qt.binding(() => mediaCard.currentLyricIndex);
                        Qt.callLater(lyricsList.performPendingSnap);
                    }

                    function lyricTextAt(idx) {
                        const list = mediaCard.syncedLyrics;
                        if (!list || idx < 0 || idx >= list.length) return "";
                        return String(list[idx].text || "");
                    }

                    function fetchLyricsForCurrentTrack() {
                        const title = (pl && pl.trackTitle) ? String(pl.trackTitle).trim() : "";
                        const artist = (pl && pl.trackArtist) ? String(pl.trackArtist).trim() : "";
                        const key = title + "|" + artist;
                        if (!title) {
                            _lastLyricsKey = "";
                            syncedLyrics = [];
                            _lyricsFetching = false;
                            return;
                        }
                        if (key === _lastLyricsKey) return;
                        _lastLyricsKey = key;
                        syncedLyrics = [];
                        _lyricsBuf = "";
                        lyricsFetchProc.running = false;
                        _lyricsFetching = true;
                        const durArg = mediaCard.trackLen > 0 ? String(Math.round(mediaCard.trackLen)) : "0";
                        lyricsFetchProc.command = ["python3", "/home/ongkung/.config/quickshell/nova/scripts/fetch-lyrics.py", title, artist, durArg];
                        lyricsFetchProc.running = true;
                    }

                    Process {
                        id: lyricsFetchProc
                        running: false
                        stdout: SplitParser {
                            onRead: data => {
                                if (data) mediaCard._lyricsBuf += String(data);
                            }
                        }
                        onExited: (code, status) => {
                            const raw = (mediaCard._lyricsBuf || "").trim();
                            mediaCard._lyricsBuf = "";
                            if (raw) {
                                try {
                                    const parsed = JSON.parse(raw);
                                    if (parsed && Array.isArray(parsed.synced)) {
                                        mediaCard.syncedLyrics = parsed.synced;
                                    }
                                } catch (e) {}
                            }
                            if (!lyricsFetchProc.running) {
                                mediaCard._lyricsFetching = false;
                            }
                        }
                    }

                    onTrackIdentityKeyChanged: {
                        Qt.callLater(mediaCard.fetchLyricsForCurrentTrack);
                        Qt.callLater(mediaCard.cropArtForCurrent);
                    }
                    Component.onCompleted: {
                        Qt.callLater(mediaCard.fetchLyricsForCurrentTrack);
                        Qt.callLater(mediaCard.cropArtForCurrent);
                    }

                    readonly property var pl: root.activePlayer
                    property bool _directArtFailed: false
                    property bool _lyricsFetching: false
                    property bool _artCropping: false
                    property string _croppedArtUrl: ""
                    property string _croppedArtKey: ""
                    property string _artCropBuf: ""

                    Timer {
                        id: artCropFallbackTimer
                        interval: 220
                        repeat: false
                        onTriggered: mediaCard._artCropping = false
                    }

                    Process {
                        id: artCropProc
                        running: false
                        stdout: SplitParser {
                            onRead: data => {
                                mediaCard._artCropBuf += String(data || "") + "\n";
                            }
                        }
                        onExited: (code, status) => {
                            artCropFallbackTimer.stop();
                            const out = String(mediaCard._artCropBuf || "").trim();
                            mediaCard._artCropBuf = "";
                            if (code === 0 && out.length > 0) {
                                mediaCard._croppedArtUrl = out;
                            }
                            if (!artCropProc.running) {
                                mediaCard._artCropping = false;
                            }
                        }
                    }

                    function cropArtForCurrent() {
                        const raw = String(mediaCard.artUrl || "").trim();
                        if (!raw || !(raw.startsWith("file://") || raw.startsWith("/"))) {
                            artCropFallbackTimer.stop();
                            _artCropping = false;
                            _croppedArtUrl = "";
                            _croppedArtKey = "";
                            return;
                        }
                        const key = mediaCard.trackIdentityKey;
                        if (key === _croppedArtKey && _croppedArtUrl.length > 0) return;
                        _croppedArtKey = key;
                        _croppedArtUrl = "";
                        _artCropBuf = "";
                        _artCropping = true;
                        artCropFallbackTimer.restart();
                        if (artCropProc.running) artCropProc.running = false;
                        artCropProc.command = ["python3", "/home/ongkung/.config/quickshell/nova/scripts/crop-art-border.py", raw];
                        artCropProc.running = true;
                    }

                    function youtubeThumbFromUrl(rawUrl) {
                        const u = String(rawUrl || "").trim();
                        if (!u) return "";
                        const m = u.match(/(?:youtube\.com\/(?:watch\?(?:[^#&]*&)*v=|shorts\/|embed\/|live\/)|youtu\.be\/)([A-Za-z0-9_-]{11})/);
                        return m ? ("https://i.ytimg.com/vi/" + m[1] + "/mqdefault.jpg") : "";
                    }

                    readonly property string directArtUrl: {
                        if (!pl) return "";
                        const direct = pl.trackArtUrl ? String(pl.trackArtUrl).trim() : "";
                        if (direct.length > 0) return direct;
                        const meta = pl.metadata;
                        if (meta && meta["mpris:artUrl"]) {
                            const mArt = String(meta["mpris:artUrl"]).trim();
                            if (mArt.length > 0) return mArt;
                        }
                        return "";
                    }
                    readonly property string fallbackArtUrl: {
                        if (!pl || !pl.metadata) return "";
                        return mediaCard.youtubeThumbFromUrl(pl.metadata["xesam:url"]);
                    }
                    readonly property string artUrl: (!mediaCard._directArtFailed && mediaCard.directArtUrl.length > 0)
                        ? mediaCard.directArtUrl
                        : mediaCard.fallbackArtUrl
                    readonly property string displayArtUrl: (mediaCard._croppedArtKey === mediaCard.trackIdentityKey && mediaCard._croppedArtUrl.length > 0)
                        ? mediaCard._croppedArtUrl
                        : (mediaCard._artCropping ? "" : mediaCard.artUrl)
                    readonly property bool hasArt: artUrl.length > 0
                    readonly property string trackIdentityKey: pl
                        ? (String(pl.trackTitle || "") + "|" + String(pl.trackArtist || "") + "|" + mediaCard.artUrl)
                        : ""

                    onPlChanged: mediaCard._directArtFailed = false
                    onDirectArtUrlChanged: mediaCard._directArtFailed = false
                    onArtUrlChanged: Qt.callLater(mediaCard.cropArtForCurrent)

                    readonly property real trackPos: (pl && pl.positionSupported) ? Math.max(0, Number(pl.position || 0)) : 0
                    readonly property real trackLen: (pl && pl.lengthSupported) ? Math.max(0, Number(pl.length || 0)) : 0
                    readonly property real progressFrac: trackLen > 0 ? Math.max(0, Math.min(1.0, trackPos / trackLen)) : 0
                    readonly property bool canSeekNow: !!(pl && pl.canSeek && pl.positionSupported && trackLen > 0)

                    // Song-theme extracted palette (shared from MediaPalette -> MediaViz so collapsed notch & SystemTab match 100%)
                    readonly property color artCol1: MediaViz.artCol1
                    readonly property color artCol2: MediaViz.artCol2
                    readonly property color artCol3: MediaViz.artCol3
                    readonly property bool isMonochromeArt: MediaViz.isMonochromeArt

                    // Creamy Gaussian-blurred album-art backdrop (full depth & mood from the cover)
                    Image {
                        id: mediaBgImg
                        anchors.fill: parent
                        visible: false
                        source: mediaCard.displayArtUrl
                        sourceSize.width: 48
                        sourceSize.height: 48
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        onStatusChanged: {
                            if (status === Image.Error && !mediaCard._directArtFailed
                                && mediaCard.directArtUrl.length > 0 && mediaCard.fallbackArtUrl.length > 0) {
                                mediaCard._directArtFailed = true;
                            }
                        }
                    }

                    MultiEffect {
                        anchors.fill: parent
                        anchors.margins: -18
                        visible: opacity > 0.01
                        source: mediaBgImg
                        autoPaddingEnabled: false
                        blurEnabled: true
                        blur: 1.0
                        blurMax: 32
                        saturation: 0.48
                        brightness: 0.06
                        opacity: (mediaCard.hasArt && !mediaCard.isMonochromeArt && mediaBgImg.status === Image.Ready) ? 0.60 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                    }

                    // Catppuccin Mocha dark gradient veil — preserves art shading while keeping lyrics crisp even on bright covers
                    Rectangle {
                        anchors.fill: parent
                        visible: mediaCard.hasArt && !mediaCard.isMonochromeArt && mediaBgImg.status === Image.Ready
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: "#5811111b" }
                            GradientStop { position: 0.55; color: "#6811111b" }
                            GradientStop { position: 1.0; color: "#8a11111b" }
                        }
                    }

                    // Active Player View
                    ColumnLayout {
                        visible: mediaCard.pl !== null
                        anchors.fill: parent
                        anchors.margins: mediaCard.isUltraCompact ? 7 : 9
                        spacing: mediaCard.isUltraCompact ? 2 : 5

                        // Row 1: Art + Info + Compact Inline Header Controls (hidden in 1-cover Hero no-lyrics mode)
                        RowLayout {
                            visible: !mediaCard.showHeroNoLyrics
                            Layout.fillWidth: true
                            Layout.fillHeight: false
                            Layout.minimumHeight: 42
                            Layout.preferredHeight: 42
                            Layout.maximumHeight: 42
                            spacing: 9

                            ClippingRectangle {
                                Layout.minimumWidth: 42
                                Layout.preferredWidth: 42
                                Layout.maximumWidth: 42
                                Layout.minimumHeight: 42
                                Layout.preferredHeight: 42
                                Layout.maximumHeight: 42
                                radius: 10
                                color: "#22ffffff"

                                Image {
                                    id: mediaThumbImg
                                    anchors.fill: parent
                                    visible: opacity > 0.01
                                    source: mediaCard.displayArtUrl
                                    sourceSize.width: 84
                                    sourceSize.height: 84
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: false
                                    opacity: (mediaCard.hasArt && status === Image.Ready) ? 1.0 : 0.0
                                    Behavior on opacity { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                                    onStatusChanged: {
                                        if (status === Image.Error && !mediaCard._directArtFailed
                                            && mediaCard.directArtUrl.length > 0 && mediaCard.fallbackArtUrl.length > 0) {
                                            mediaCard._directArtFailed = true;
                                        }
                                    }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: !mediaCard.hasArt || mediaThumbImg.status !== Image.Ready
                                    text: "󰝚"
                                    color: Theme.textMuted
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 20
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.fillHeight: false
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 5

                                    Rectangle {
                                        width: 7
                                        height: 7
                                        radius: 4
                                        color: (mediaCard.pl && mediaCard.pl.isPlaying) ? Theme.green : Theme.textDim
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: (mediaCard.pl && mediaCard.pl.identity) ? String(mediaCard.pl.identity) : "MEDIA"
                                        color: (mediaCard.pl && mediaCard.pl.isPlaying) ? Theme.green : Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                        font.weight: Font.Bold
                                        elide: Text.ElideRight
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: (mediaCard.pl && mediaCard.pl.trackTitle) ? String(mediaCard.pl.trackTitle) : "Unknown title"
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: (mediaCard.pl && mediaCard.pl.trackArtist) ? String(mediaCard.pl.trackArtist) : "Unknown artist"
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                }
                            }

                            Row {
                                visible: !mediaCard.showLyricsArea
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 5

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 26
                                    height: 26
                                    radius: 13
                                    color: prevMouse.containsMouse ? "#32ffffff" : "#1cffffff"
                                    opacity: (mediaCard.pl && mediaCard.pl.canGoPrevious) ? 1.0 : 0.4

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰒮"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 11
                                    }

                                    MouseArea {
                                        id: prevMouse
                                        anchors.fill: parent
                                        enabled: !!(mediaCard.pl && mediaCard.pl.canGoPrevious)
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: if (mediaCard.pl) mediaCard.pl.previous()
                                    }
                                }

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 32
                                    height: 28
                                    radius: 14
                                    color: playMouse.containsMouse ? "#46ffffff" : "#30ffffff"

                                    Text {
                                        anchors.centerIn: parent
                                        text: (mediaCard.pl && mediaCard.pl.isPlaying) ? "󰏤" : "󰐊"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 13
                                    }

                                    MouseArea {
                                        id: playMouse
                                        anchors.fill: parent
                                        enabled: !!(mediaCard.pl && mediaCard.pl.canTogglePlaying)
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (!mediaCard.pl) return;
                                            if (mediaCard.pl.isPlaying) {
                                                MediaViz.latchPause();
                                            } else {
                                                MediaViz.clearPauseLatch();
                                            }
                                            mediaCard.pl.togglePlaying();
                                        }
                                    }
                                }

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 26
                                    height: 26
                                    radius: 13
                                    color: nextMouse.containsMouse ? "#32ffffff" : "#1cffffff"
                                    opacity: (mediaCard.pl && mediaCard.pl.canGoNext) ? 1.0 : 0.4

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰒭"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 11
                                    }

                                    MouseArea {
                                        id: nextMouse
                                        anchors.fill: parent
                                        enabled: !!(mediaCard.pl && mediaCard.pl.canGoNext)
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: if (mediaCard.pl) mediaCard.pl.next()
                                    }
                                }
                            }
                        }

                        // Row 1.5: Live Synced Lyrics (or larger cover art fallback) when Media card expands
                        Item {
                            visible: mediaCard.showLyricsArea
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true

                            // Smooth Apple-Music-style centered scrolling synced lyrics ListView
                            Item {
                                id: lyricsStage
                                readonly property bool showing: mediaCard.syncedLyrics.length > 0
                                opacity: showing ? 1.0 : 0.0
                                visible: opacity > 0.01
                                anchors.fill: parent
                                anchors.leftMargin: 4
                                anchors.rightMargin: 4
                                anchors.topMargin: 6
                                anchors.bottomMargin: 4
                                Behavior on opacity { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

                                ListView {
                                    id: lyricsList
                                    property bool userScrolling: false
                                    property bool _snapping: false
                                    property bool _needsSnap: true
                                    anchors.fill: parent
                                    clip: true
                                    interactive: true
                                    boundsBehavior: Flickable.StopAtBounds
                                    spacing: mediaCard.showFullLyrics ? 10 : 5
                                    model: mediaCard.displayLyrics
                                    currentIndex: mediaCard.currentLyricIndex
                                    highlightFollowsCurrentItem: !userScrolling
                                    highlightRangeMode: userScrolling ? ListView.NoHighlightRange : ListView.StrictlyEnforceRange
                                    preferredHighlightBegin: Math.round(height * 0.42)
                                    preferredHighlightEnd: Math.round(height * 0.58)
                                    highlightMoveDuration: _snapping ? 0 : 240
                                    highlightMoveVelocity: -1

                                    topMargin: Math.round(height * 0.44)
                                    bottomMargin: Math.round(height * 0.44)

                                    function enterUserScroll() {
                                        if (!userScrolling) {
                                            userScrolling = true;
                                            // Detach currentIndex so a new lyric line never yanks the viewport while reading
                                            currentIndex = -1;
                                        }
                                        lyricResyncTimer.restart();
                                    }

                                    function performPendingSnap() {
                                        if (!_needsSnap || !visible || height <= 0 || count <= 0) return;
                                        const idx = mediaCard.currentLyricIndex;
                                        if (idx < 0 || idx >= count) return;
                                        _needsSnap = false;
                                        _snapping = true;
                                        userScrolling = false;
                                        currentIndex = Qt.binding(() => mediaCard.currentLyricIndex);
                                        positionViewAtIndex(idx, ListView.Center);
                                        Qt.callLater(() => {
                                            if (visible && height > 0 && idx < count) {
                                                positionViewAtIndex(idx, ListView.Center);
                                            }
                                            _snapping = false;
                                        });
                                    }

                                    onVisibleChanged: {
                                        if (visible && _needsSnap) Qt.callLater(performPendingSnap);
                                    }
                                    onHeightChanged: {
                                        if (visible && height > 0 && _needsSnap) Qt.callLater(performPendingSnap);
                                    }
                                    onCountChanged: {
                                        if (visible && height > 0 && count > 0 && _needsSnap) Qt.callLater(performPendingSnap);
                                    }

                                    onMovementStarted: enterUserScroll()
                                    onMovementEnded: lyricResyncTimer.restart()
                                    onDraggingChanged: {
                                        if (dragging) enterUserScroll();
                                        else if (userScrolling) lyricResyncTimer.restart();
                                    }

                                    WheelHandler {
                                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                        blocking: false
                                        onWheel: (event) => {
                                            event.accepted = false;
                                            lyricsList.enterUserScroll();
                                        }
                                    }

                                    Timer {
                                        id: lyricResyncTimer
                                        interval: 3500
                                        repeat: false
                                        onTriggered: {
                                            if (lyricsList.dragging || lyricsList.flicking) {
                                                lyricResyncTimer.restart();
                                                return;
                                            }
                                            lyricsList.userScrolling = false;
                                            lyricsList.currentIndex = Qt.binding(() => mediaCard.currentLyricIndex);
                                        }
                                    }

                                    delegate: Item {
                                        id: lLine
                                        required property var modelData
                                        required property int index
                                        readonly property bool isBreakLine: !!(modelData && modelData.isBreak)
                                        readonly property bool isCurrent: mediaCard.currentLyricIndex >= 0 && index === mediaCard.currentLyricIndex
                                        readonly property int dist: Math.abs(index - Math.max(0, mediaCard.currentLyricIndex))
                                        width: lyricsList.width
                                        height: lLineTxt.implicitHeight + 2

                                        Text {
                                            id: lLineTxt
                                            anchors.centerIn: parent
                                            width: parent.width
                                            horizontalAlignment: Text.AlignHCenter
                                            transformOrigin: Item.Center
                                            wrapMode: Text.WordWrap
                                            maximumLineCount: 2
                                            lineHeight: 1.18
                                            elide: Text.ElideRight
                                            text: String((lLine.modelData && lLine.modelData.text) || "")
                                            color: lLine.isCurrent ? "#ffffff" : "#b4c2e2"
                                            font.family: Theme.fontUI
                                            font.pixelSize: mediaCard.showFullLyrics ? 15 : 13
                                            font.weight: Font.DemiBold
                                            scale: lLine.isCurrent ? 1.0 : (lyricsList.userScrolling ? 0.90 : (lLine.dist === 1 ? 0.86 : 0.80))
                                            opacity: lLine.isCurrent
                                                ? 1.0
                                                : (lyricsList.userScrolling
                                                    ? 0.62
                                                    : (lLine.dist === 1 ? 0.44 : (lLine.dist === 2 ? 0.16 : 0.0)))

                                            Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                                            Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                                            Behavior on color { ColorAnimation { duration: 220; easing.type: Easing.OutCubic } }
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            enabled: mediaCard.canSeekNow
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (mediaCard.pl && lLine.modelData) {
                                                    lyricResyncTimer.stop();
                                                    lyricsList.userScrolling = false;
                                                    lyricsList.currentIndex = Qt.binding(() => mediaCard.currentLyricIndex);
                                                    mediaCard.pl.position = Math.max(0, Number(lLine.modelData.t || 0));
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Clean 1-cover Hero Now Playing layout when no synced lyrics exist (waits for fetch to avoid flashing)
                            Column {
                                id: heroStage
                                readonly property bool showing: !mediaCard._lyricsFetching && mediaCard.syncedLyrics.length === 0
                                opacity: showing ? 1.0 : 0.0
                                visible: opacity > 0.01
                                anchors.centerIn: parent
                                width: parent.width - 16
                                spacing: mediaCard.showFullLyrics ? 10 : 4
                                Behavior on opacity { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }

                                ClippingRectangle {
                                    visible: mediaCard.showFullLyrics
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 124
                                    height: 124
                                    radius: 14
                                    color: "#22ffffff"

                                    Image {
                                        anchors.fill: parent
                                        visible: opacity > 0.01
                                        source: mediaCard.displayArtUrl
                                        sourceSize.width: 248
                                        sourceSize.height: 248
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        opacity: (mediaCard.hasArt && status === Image.Ready) ? 1.0 : 0.0
                                        Behavior on opacity { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: !mediaCard.hasArt
                                        text: "󰝚"
                                        color: Theme.textMuted
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 40
                                    }
                                }

                                Column {
                                    visible: mediaCard.showFullLyrics
                                    width: parent.width
                                    spacing: 2

                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: (mediaCard.pl && mediaCard.pl.trackTitle) ? String(mediaCard.pl.trackTitle) : "Unknown title"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 14
                                        font.weight: Font.Bold
                                    }

                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: (mediaCard.pl && mediaCard.pl.trackArtist) ? String(mediaCard.pl.trackArtist) : "Unknown artist"
                                        color: Theme.textSecondary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                    }
                                }

                                // In medium 228px mode (header is visible), just show a quiet note icon
                                Text {
                                    visible: !mediaCard.showFullLyrics
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "󰝚"
                                    color: "#44cdd6f4"
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 22
                                }
                            }
                        }

                        // Row 2: Classic 2-way mirrored live PipeWire visualizer (hidden in 70px 1-row mode)
                        Item {
                            id: vizBand
                            visible: !mediaCard.isUltraCompact
                            Layout.fillWidth: true
                            Layout.fillHeight: !mediaCard.showLyricsArea
                            Layout.preferredHeight: mediaCard.showLyricsArea ? (mediaCard.showFullLyrics ? 42 : 34) : -1

                            RowLayout {
                                anchors.fill: parent
                                spacing: 4

                                Repeater {
                                    model: root.vizBarCount

                                    delegate: Item {
                                        id: barSlot
                                        required property int index
                                        readonly property real norm: Math.max(0.0, Math.min(1.0, (Number(MediaViz.bars[index] || 0) / 1000.0) * MediaViz.meltScale))
                                        readonly property color barCol: MediaViz.colorFor(index)
                                        readonly property real barH: Math.max(4, 4 + (height - 4) * barSlot.norm)

                                        Layout.fillWidth: true
                                        Layout.preferredWidth: 1
                                        Layout.fillHeight: true

                                        // Soft behind-bar peak glow halo
                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: parent.width + 6
                                            height: mainBar.height + 10
                                            radius: Math.max(4, width * 0.5)
                                            color: barSlot.barCol
                                            opacity: Math.max(0.0, (barSlot.norm - 0.30) * 0.26)
                                        }

                                        // Main 2-way symmetric pill bar
                                        Rectangle {
                                            id: mainBar
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            radius: Math.max(2, width * 0.5)
                                            height: barSlot.barH
                                            color: barSlot.barCol
                                            opacity: 0.58 + 0.42 * barSlot.norm
                                        }
                                    }
                                }
                            }
                        }

                        // Row 4: Centered playback controls when expanded lyrics mode gives header full width
                        Item {
                            visible: mediaCard.showLyricsArea
                            Layout.fillWidth: true
                            Layout.preferredHeight: 30

                            Row {
                                anchors.centerIn: parent
                                spacing: 14

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 28
                                    height: 28
                                    radius: 14
                                    color: bPrevM.containsMouse ? "#32ffffff" : "#18ffffff"
                                    opacity: (mediaCard.pl && mediaCard.pl.canGoPrevious) ? 1.0 : 0.4

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰒮"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 12
                                    }

                                    MouseArea {
                                        id: bPrevM
                                        anchors.fill: parent
                                        enabled: !!(mediaCard.pl && mediaCard.pl.canGoPrevious)
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: if (mediaCard.pl) mediaCard.pl.previous()
                                    }
                                }

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 34
                                    height: 30
                                    radius: 15
                                    color: bPlayM.containsMouse ? "#46ffffff" : "#2effffff"

                                    Text {
                                        anchors.centerIn: parent
                                        text: (mediaCard.pl && mediaCard.pl.isPlaying) ? "󰏤" : "󰐊"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 14
                                    }

                                    MouseArea {
                                        id: bPlayM
                                        anchors.fill: parent
                                        enabled: !!(mediaCard.pl && mediaCard.pl.canTogglePlaying)
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (!mediaCard.pl) return;
                                            if (mediaCard.pl.isPlaying) MediaViz.latchPause();
                                            else MediaViz.clearPauseLatch();
                                            mediaCard.pl.togglePlaying();
                                        }
                                    }
                                }

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 28
                                    height: 28
                                    radius: 14
                                    color: bNextM.containsMouse ? "#32ffffff" : "#18ffffff"
                                    opacity: (mediaCard.pl && mediaCard.pl.canGoNext) ? 1.0 : 0.4

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰒭"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 12
                                    }

                                    MouseArea {
                                        id: bNextM
                                        anchors.fill: parent
                                        enabled: !!(mediaCard.pl && mediaCard.pl.canGoNext)
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: if (mediaCard.pl) mediaCard.pl.next()
                                    }
                                }
                            }
                        }
                    }

                    // Idle Empty Media State (exact same 158px card size as active player)
                    Column {
                        visible: mediaCard.pl === null
                        anchors.centerIn: parent
                        spacing: 8

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "󰝚"
                            color: "#80ffffff"
                            font.family: Theme.fontIcon
                            font.pixelSize: 28
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Nothing playing"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }
                }

            // Bottom-Left (36x316): Icon-Only 4-Button Power Strip
        }
    }
}
