.pragma library

// Pure stateless calendar math matching nova-daemon's exact schema:
// - Repeating items use `slots: [{ days: [0..6 Sun=0], start, end, note: JSON({from,until,skip,archived}) }]`
// - Special dates use `tag: "special"`, `date: "2000-MM-DD"`, `note: "YYYY"`, `title: "emote | title"`
// - O(N) pre-indexed month lookup & connected-component overlap timeline layout.

var SHORT_MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
var FULL_MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
var SHORT_DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
var WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

function toList(v) {
    if (!v || typeof v === "string" || typeof v.length !== "number") return [];
    var out = [];
    for (var i = 0; i < v.length; i++) out.push(v[i]);
    return out;
}

function pad2(n) {
    var v = Math.floor(Number(n || 0));
    return v < 10 ? ("0" + v) : String(v);
}

function formatDateKey(y, m0, d) {
    return y + "-" + pad2(m0 + 1) + "-" + pad2(d);
}

function todayKey(nowDate) {
    var dt = nowDate || new Date();
    return formatDateKey(dt.getFullYear(), dt.getMonth(), dt.getDate());
}

function isValidDateKey(raw) {
    var s = String(raw || "").trim();
    var m = s.match(/^(\d{4})-(\d{2})-(\d{2})$/);
    if (!m) return false;
    var y = parseInt(m[1], 10);
    var mo = parseInt(m[2], 10);
    var d = parseInt(m[3], 10);
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return false;
    var dt = new Date(y, mo - 1, d);
    return dt.getFullYear() === y && dt.getMonth() === (mo - 1) && dt.getDate() === d;
}

function parseDateKey(key) {
    var parts = String(key || "").split("-");
    var y = parseInt(parts[0], 10) || new Date().getFullYear();
    var m = parseInt(parts[1], 10) || 1;
    var d = parseInt(parts[2], 10) || 1;
    return new Date(y, m - 1, d);
}

function buildMonthCells(year, monthIndex) {
    var firstDow = new Date(year, monthIndex, 1).getDay();
    var leading = (firstDow + 6) % 7; // Monday start
    var daysInMonth = new Date(year, monthIndex + 1, 0).getDate();
    // Center 4-week months (e.g. Feb 2027) with 1 row before & 1 after
    if (leading + daysInMonth <= 28) leading += 7;
    var prevMonthDays = new Date(year, monthIndex, 0).getDate();

    var cells = [];
    for (var i = leading - 1; i >= 0; i--) {
        var pm = monthIndex === 0 ? 11 : monthIndex - 1;
        var py = monthIndex === 0 ? year - 1 : year;
        var d = prevMonthDays - i;
        cells.push({ day: d, key: formatDateKey(py, pm, d), muted: true });
    }
    for (var day = 1; day <= daysInMonth; day++) {
        cells.push({ day: day, key: formatDateKey(year, monthIndex, day), muted: false });
    }
    var nextD = 1;
    while (cells.length < 42) {
        var nm = monthIndex === 11 ? 0 : monthIndex + 1;
        var ny = monthIndex === 11 ? year + 1 : year;
        cells.push({ day: nextD, key: formatDateKey(ny, nm, nextD), muted: true });
        nextD++;
    }
    return cells;
}

function buildMonthRows(cells) {
    var rows = [];
    for (var r = 0; r < 6; r++) {
        rows.push(cells.slice(r * 7, r * 7 + 7));
    }
    return rows;
}

function findWeekIndex(rows, dateKey) {
    for (var r = 0; r < rows.length; r++) {
        var row = rows[r];
        for (var c = 0; c < row.length; c++) {
            if (row[c] && row[c].key === dateKey) return r;
        }
    }
    return 0;
}

function timeSortMinutes(raw) {
    var s = String(raw || "").trim();
    var m = s.match(/^(\d{1,2}):(\d{2})$/);
    if (!m) return 24 * 60 + 1;
    var h = parseInt(m[1], 10);
    var mi = parseInt(m[2], 10);
    if (isNaN(h) || isNaN(mi) || h < 0 || h > 23 || mi < 0 || mi > 59) return 24 * 60 + 1;
    return h * 60 + mi;
}

function formatTimeSpan(start, end) {
    var st = String(start || "").trim();
    var en = String(end || "").trim();
    if (st && en) return st + "–" + en;
    return st;
}

function formatNowLabel(totalMin) {
    var h = Math.floor(totalMin / 60) % 24;
    var m = totalMin % 60;
    return pad2(h) + ":" + pad2(m);
}

// Persists optional repeat bounds (from/until/skip/archived) inside slot.note
function slotMeta(item, slot) {
    var meta = { from: "", until: "", skip: [], archived: false };
    if (slot && typeof slot.note === "string") {
        var raw = slot.note.trim();
        if (raw.charAt(0) === "{") {
            try {
                var parsed = JSON.parse(raw);
                if (parsed && typeof parsed === "object") {
                    if (parsed.from) meta.from = String(parsed.from).trim();
                    if (parsed.until) meta.until = String(parsed.until).trim();
                    if (parsed.skip) meta.skip = toList(parsed.skip).map(String);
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
        var s = (slot && slot.skipDates) ? toList(slot.skipDates) : ((item && item.skipDates) ? toList(item.skipDates) : []);
        if (s.length > 0) meta.skip = s.map(String);
    }
    return meta;
}

function encodeSlotMeta(fromKey, untilKey, skipArr, archived) {
    var obj = {};
    if (fromKey) obj.from = String(fromKey).trim();
    if (untilKey) obj.until = String(untilKey).trim();
    var skips = toList(skipArr);
    if (skips.length > 0) obj.skip = skips.map(String);
    if (archived) obj.archived = true;
    return Object.keys(obj).length > 0 ? JSON.stringify(obj) : "";
}

function slotMatchesDate(item, slot, dateKey, curTodayKey) {
    if (!item || !slot) return false;
    var days = toList(slot.days);
    if (days.length === 0) return false;
    var dow = parseDateKey(dateKey).getDay(); // Sunday = 0
    if (days.indexOf(dow) === -1) return false;
    var meta = slotMeta(item, slot);
    if (meta.from && dateKey < meta.from) return false;
    if (meta.until && dateKey > meta.until) return false;
    if (meta.archived && curTodayKey && dateKey >= curTodayKey) return false;
    if (meta.skip.length > 0 && meta.skip.indexOf(dateKey) !== -1) return false;
    return true;
}

function repeatItemStart(item) {
    if (!item) return "";
    var slots = toList(item.slots);
    return slotMeta(item, slots.length > 0 ? slots[0] : null).from;
}

function repeatItemUntil(item) {
    if (!item) return "";
    var slots = toList(item.slots);
    return slotMeta(item, slots.length > 0 ? slots[0] : null).until;
}

function repeatSummary(item) {
    if (!item) return "";
    var slots = toList(item.slots);
    if (slots.length === 0) return "";
    var dayOrder = [1, 2, 3, 4, 5, 6, 0];
    var slot = slots[0];
    var days = toList(slot.days).map(Number);
    var picked = [];
    for (var i = 0; i < dayOrder.length; i++) {
        if (days.indexOf(dayOrder[i]) !== -1) picked.push(SHORT_DAYS[dayOrder[i]]);
    }
    var dayTxt = picked.length === 7 ? "Every day" : picked.join(", ");
    var tm = formatTimeSpan(slot.start, slot.end);
    var until = repeatItemUntil(item);
    var out = dayTxt + (tm ? (" · " + tm) : "");
    if (until) out += " · until " + until;
    return out;
}

function activeRepeats(items, curTodayKey) {
    var list = toList(items);
    var out = [];
    for (var i = 0; i < list.length; i++) {
        var it = list[i];
        var slots = it ? toList(it.slots) : [];
        if (slots.length === 0) continue;
        var meta = slotMeta(it, slots[0]);
        if (!meta.archived && (!meta.until || meta.until >= curTodayKey)) out.push(it);
    }
    return out;
}

function endedRepeats(items, curTodayKey) {
    var list = toList(items);
    var out = [];
    for (var i = 0; i < list.length; i++) {
        var it = list[i];
        var slots = it ? toList(it.slots) : [];
        if (slots.length === 0) continue;
        var meta = slotMeta(it, slots[0]);
        if (meta.archived || (meta.until && meta.until < curTodayKey)) out.push(it);
    }
    return out;
}

function specialItems(items) {
    var list = toList(items);
    var out = [];
    for (var i = 0; i < list.length; i++) {
        var it = list[i];
        if (!it || String(it.tag || "") !== "special") continue;
        var d = String(it.date || "").trim();
        if (!/^\d{4}-\d{2}-\d{2}$/.test(d)) continue;
        out.push(it);
    }
    out.sort(function(a, b) {
        return String(a.date || "").slice(5).localeCompare(String(b.date || "").slice(5));
    });
    return out;
}

function parseSpecialTitle(raw) {
    var s = String(raw || "").trim();
    var idx = s.indexOf("|");
    if (idx === -1) return { emote: "", title: s || "Special date" };
    var left = s.slice(0, idx).trim();
    var right = s.slice(idx + 1).trim();
    return {
        emote: left,
        title: right || left || "Special date"
    };
}

function specialIconKind(raw) {
    var s = String(raw || "").replace(/\uFE0F/g, "").trim().toLowerCase();
    if (!s) return "";
    if (s === "🎂" || s === "🧁" || s === "bd" || s === "bday" || s === "birthday" || s === "cake") {
        return "birthday";
    }
    if (s === "💕" || s === "❤" || s === "♥" || s === "💖" || s === "💗"
            || s === "💓" || s === "💘" || s === "💝" || s === "💞" || s === "🫶"
            || s === "anni" || s === "anniversary" || s === "heart" || s === "love") {
        return "anniversary";
    }
    return "";
}

function applySpecialEmote(rawTitle, emoteToken) {
    var s = String(rawTitle || "");
    var idx = s.indexOf("|");
    var body = (idx === -1 ? s : s.slice(idx + 1)).trim();
    var tok = String(emoteToken || "").trim();
    if (!tok) return body;
    return body ? (tok + " | " + body) : (tok + " | ");
}

function parseSpecialDateInput(raw) {
    var s = String(raw || "").trim();
    var m = s.match(/^(\d{4})-(\d{2})-(\d{2})$/);
    var mm, dd, yy = "";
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
    // Validate with leap year 2000 so 29-02 stays allowed
    var test = new Date(2000, mm - 1, dd);
    if (test.getMonth() !== mm - 1 || test.getDate() !== dd) return null;
    return {
        mmdd: pad2(mm) + "-" + pad2(dd),
        year: yy
    };
}

function specialSummary(itemObj) {
    if (!itemObj) return "Yearly";
    var d = String(itemObj.date || "").trim();
    var label = "Yearly";
    if (/^\d{4}-\d{2}-\d{2}$/.test(d)) {
        var mm = Number(d.slice(5, 7));
        var dd = Number(d.slice(8, 10));
        label = (SHORT_MONTHS[mm - 1] || "") + " " + dd;
    }
    var yr = String(itemObj.note || "").trim();
    return /^\d{4}$/.test(yr) ? (label + " · since " + yr) : (label + " · yearly");
}

function specialsForDate(items, dateKey, defaultSpecialColor) {
    var k = String(dateKey || "");
    if (!/^\d{4}-\d{2}-\d{2}$/.test(k)) return [];
    var targetYear = Number(k.slice(0, 4));
    var targetMmdd = k.slice(5);
    var list = specialItems(items);
    var out = [];
    for (var i = 0; i < list.length; i++) {
        var it = list[i];
        if (String(it.date || "").trim().slice(5) !== targetMmdd) continue;
        var noteYr = String(it.note || "").trim();
        var yearsLabel = "";
        if (/^\d{4}$/.test(noteYr)) {
            var diff = targetYear - Number(noteYr);
            if (diff > 0) yearsLabel = diff + "y";
        }
        var parsedTitle = parseSpecialTitle(it.title);
        out.push({
            item: it,
            emote: parsedTitle.emote,
            title: parsedTitle.title,
            color: String(it.color || defaultSpecialColor || ""),
            yearsLabel: yearsLabel
        });
    }
    return out;
}

// O(N) pre-indexed lookup for all 42 month cells (replaces O(42 * N) scans).
// Only one-time timed events show as month dots; weekly classes & yearly special dates stay quiet.
function buildDateIndex(items, cells, curTodayKey, defaultColor, defaultSpecialColor) {
    var list = toList(items);
    var dotsByDate = {};
    var specialsByDate = {};
    var specialsByMmdd = {};

    for (var i = 0; i < list.length; i++) {
        var it = list[i];
        if (!it) continue;
        var tag = String(it.tag || "");
        if (tag === "special") {
            var sd = String(it.date || "").trim();
            if (/^\d{4}-\d{2}-\d{2}$/.test(sd)) {
                var mmdd = sd.slice(5);
                if (!specialsByMmdd[mmdd]) specialsByMmdd[mmdd] = [];
                specialsByMmdd[mmdd].push(it);
            }
            continue;
        }
        var slots = toList(it.slots);
        if (slots.length === 0 && it.date) {
            var dk = String(it.date);
            if (!dotsByDate[dk]) dotsByDate[dk] = [];
            if (dotsByDate[dk].length < 3) {
                dotsByDate[dk].push(String(it.color || defaultColor || ""));
            }
        }
    }

    if (Array.isArray(cells)) {
        for (var c = 0; c < cells.length; c++) {
            var cell = cells[c];
            if (!cell || !cell.key) continue;
            var key = String(cell.key);
            var cellMmdd = key.slice(5);
            var cellYear = Number(key.slice(0, 4));
            var spList = specialsByMmdd[cellMmdd];
            if (spList) {
                var mapped = [];
                for (var s = 0; s < spList.length; s++) {
                    var sp = spList[s];
                    var ny = String(sp.note || "").trim();
                    var yl = "";
                    if (/^\d{4}$/.test(ny)) {
                        var diff = cellYear - Number(ny);
                        if (diff > 0) yl = diff + "y";
                    }
                    var pt = parseSpecialTitle(sp.title);
                    mapped.push({
                        item: sp,
                        emote: pt.emote,
                        title: pt.title,
                        color: String(sp.color || defaultSpecialColor || ""),
                        yearsLabel: yl
                    });
                }
                specialsByDate[key] = mapped;
            }
        }
    }

    return { dotsByDate: dotsByDate, specialsByDate: specialsByDate };
}

function occurrencesForDate(items, dateKey, curTodayKey) {
    var list = toList(items);
    var schedule = [];
    var todos = [];
    for (var i = 0; i < list.length; i++) {
        var item = list[i];
        if (!item) continue;
        if (String(item.tag || "") === "special") continue;
        var doneDates = item.doneDates || {};
        var slots = toList(item.slots);
        if (slots.length > 0) {
            for (var s = 0; s < slots.length; s++) {
                var slot = slots[s];
                if (slotMatchesDate(item, slot, dateKey, curTodayKey)) {
                    var dk = dateKey + ":" + s;
                    schedule.push({
                        item: item,
                        isRep: true,
                        doneKey: dk,
                        done: !!doneDates[dk],
                        start: String(slot.start || "").trim(),
                        end: String(slot.end || "").trim(),
                        timeLabel: formatTimeSpan(slot.start, slot.end)
                    });
                }
            }
        } else if (item.date === dateKey) {
            var st = String(item.start || "").trim();
            var en = String(item.end || "").trim();
            var entry = {
                item: item,
                isRep: false,
                doneKey: dateKey,
                done: !!doneDates[dateKey],
                start: st,
                end: en,
                timeLabel: formatTimeSpan(st, en)
            };
            if (st.length > 0) schedule.push(entry);
            else todos.push(entry);
        }
    }
    schedule.sort(function(a, b) { return timeSortMinutes(a.start) - timeSortMinutes(b.start); });
    return { schedule: schedule, todos: todos };
}

function normalizeTimeToken(tok) {
    var s = String(tok || "").trim();
    var h = -1;
    var m = -1;
    var mc = s.match(/^(\d{1,2}):(\d{2})$/);
    if (mc) {
        h = parseInt(mc[1], 10);
        m = parseInt(mc[2], 10);
    } else {
        var md = s.match(/^(\d{3,4})$/);
        if (md) {
            var digits = md[1];
            h = parseInt(digits.slice(0, digits.length - 2), 10);
            m = parseInt(digits.slice(-2), 10);
        }
    }
    if (isNaN(h) || isNaN(m) || h < 0 || h > 23 || m < 0 || m > 59) return "";
    return pad2(h) + ":" + pad2(m);
}

function parseQuickTaskText(rawText) {
    var raw = String(rawText || "").trim();
    if (!raw) return null;
    var T = "(?:\\d{1,2}:\\d{2}|\\d{3,4})";
    function tryPair(a, b, ttl) {
        var st = normalizeTimeToken(a);
        var en = normalizeTimeToken(b);
        var cleanT = String(ttl || "").trim();
        if (st && en && cleanT) return { title: cleanT, start: st, end: en };
        return null;
    }
    function trySingle(a, ttl) {
        var st = normalizeTimeToken(a);
        var cleanT = String(ttl || "").trim();
        if (st && cleanT) return { title: cleanT, start: st, end: "" };
        return null;
    }

    var m = raw.match(new RegExp("^(" + T + ")(?:\\s*[-–—]\\s*|\\s+)(" + T + ")\\s+(.+)$"));
    if (m) {
        var r1 = tryPair(m[1], m[2], m[3]);
        if (r1) return r1;
    }
    m = raw.match(new RegExp("^(.+?)\\s+(" + T + ")(?:\\s*[-–—]\\s*|\\s+)(" + T + ")$"));
    if (m) {
        var r2 = tryPair(m[2], m[3], m[1]);
        if (r2) return r2;
    }
    m = raw.match(new RegExp("^(" + T + ")\\s+(.+)$"));
    if (m) {
        var r3 = trySingle(m[1], m[2]);
        if (r3) return r3;
    }
    m = raw.match(new RegExp("^(.+?)\\s+(" + T + ")$"));
    if (m) {
        var r4 = trySingle(m[2], m[1]);
        if (r4) return r4;
    }
    return null;
}

function validateParsedEvent(parsed) {
    if (!parsed) return "Include time · e.g. 1300 1630 lecture";
    if (parsed.end && parsed.end.length > 0) {
        var stMin = timeSortMinutes(parsed.start);
        var enMin = timeSortMinutes(parsed.end);
        if (enMin <= stMin) return "End time must be after start time";
    }
    return "";
}

function formatItemForEdit(item) {
    if (!item) return "";
    var st = String(item.start || "").trim();
    var en = String(item.end || "").trim();
    var ttl = String(item.title || "").trim();
    if (st && en) return st + "-" + en + " " + ttl;
    if (st) return st + " " + ttl;
    return ttl;
}

// Connected-component overlap column assignment (propagates true cluster-wide `cols` to every block)
function computeTimelineLayout(rangeItems) {
    var items = (Array.isArray(rangeItems) ? rangeItems : []).slice();
    items.sort(function(a, b) {
        return (a.startMin - b.startMin) || (b.endMin - a.endMin);
    });

    var cluster = [];
    var clusterEnd = -1;
    var active = [];

    function flushCluster() {
        var maxCols = 1;
        for (var i = 0; i < cluster.length; i++) {
            if (cluster[i].col + 1 > maxCols) maxCols = cluster[i].col + 1;
        }
        for (var j = 0; j < cluster.length; j++) {
            cluster[j].cols = maxCols;
        }
        cluster = [];
        active = [];
        clusterEnd = -1;
    }

    for (var i = 0; i < items.length; i++) {
        var cur = items[i];
        if (cluster.length > 0 && cur.startMin >= clusterEnd) {
            flushCluster();
        }
        active = active.filter(function(a) { return a.endMin > cur.startMin; });
        var used = {};
        for (var k = 0; k < active.length; k++) used[active[k].col] = true;
        var col = 0;
        while (used[col]) col++;
        cur.col = col;
        cur.cols = 1;
        active.push(cur);
        cluster.push(cur);
        if (cur.endMin > clusterEnd) clusterEnd = cur.endMin;
    }
    if (cluster.length > 0) flushCluster();
    return items;
}

function splitTimeline(schedule, defaultRangeColor, defaultFlagColor) {
    var list = (schedule && schedule.length > 0) ? schedule : [];
    var ranges = [];
    var flagGroups = [];
    var flagByKey = {};

    for (var i = 0; i < list.length; i++) {
        var entry = list[i];
        if (!entry) continue;
        var stMin = timeSortMinutes(entry.start);
        if (stMin >= 24 * 60) continue;
        var enStr = String(entry.end || "").trim();
        var enMin = enStr.length > 0 ? timeSortMinutes(enStr) : -1;
        if (enMin > stMin && enMin <= 24 * 60) {
            ranges.push({
                entry: entry,
                startMin: stMin,
                endMin: enMin,
                color: (entry.item && entry.item.color) ? entry.item.color : (defaultRangeColor || "")
            });
        } else {
            var key = String(entry.start || entry.timeLabel || "");
            if (!flagByKey[key]) {
                var g = {
                    timeLabel: key,
                    startMin: stMin,
                    color: (entry.item && entry.item.color) ? entry.item.color : (defaultFlagColor || ""),
                    entries: []
                };
                flagByKey[key] = g;
                flagGroups.push(g);
            }
            flagByKey[key].entries.push(entry);
        }
    }

    var laidOut = computeTimelineLayout(ranges);
    for (var j = 0; j < laidOut.length; j++) {
        var ev = laidOut[j];
        ev.hasStartFlag = false;
        for (var k = 0; k < flagGroups.length; k++) {
            var diff = flagGroups[k].startMin - ev.startMin;
            if (diff >= -5 && diff <= 20) {
                ev.hasStartFlag = true;
                break;
            }
        }
    }
    for (var fk = 0; fk < flagGroups.length; fk++) {
        var fg = flagGroups[fk];
        fg.inRange = false;
        fg.rangeColor = "";
        for (var r = 0; r < laidOut.length; r++) {
            if (fg.startMin >= laidOut[r].startMin && fg.startMin <= laidOut[r].endMin) {
                fg.inRange = true;
                fg.rangeColor = String(laidOut[r].color || "");
                break;
            }
        }
    }
    return { ranges: laidOut, flags: flagGroups };
}
