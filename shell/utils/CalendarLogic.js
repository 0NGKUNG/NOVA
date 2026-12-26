.pragma library

// Pure stateless calendar math, quick-add NLP parser, slot metadata codec,
// O(N) date-index builder, and connected-component timeline overlap layout.

var SHORT_MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
var WEEKDAY_NAMES = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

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
    var s = String(key || "").trim();
    var m = s.match(/^(\d{4})-(\d{2})-(\d{2})$/);
    if (!m) return new Date();
    return new Date(parseInt(m[1], 10), parseInt(m[2], 10) - 1, parseInt(m[3], 10));
}

function buildMonthCells(year, month0) {
    var first = new Date(year, month0, 1);
    var startOffset = (first.getDay() + 6) % 7; // Monday = 0
    var startDate = new Date(year, month0, 1 - startOffset);
    var cells = [];
    for (var i = 0; i < 42; i++) {
        var dt = new Date(startDate.getFullYear(), startDate.getMonth(), startDate.getDate() + i);
        cells.push({
            key: formatDateKey(dt.getFullYear(), dt.getMonth(), dt.getDate()),
            day: dt.getDate(),
            month: dt.getMonth(),
            year: dt.getFullYear(),
            inMonth: dt.getMonth() === month0 && dt.getFullYear() === year,
            weekday: (dt.getDay() + 6) % 7
        });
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

function timeToMinutes(raw) {
    var s = String(raw || "").trim();
    var m = s.match(/^(\d{1,2}):(\d{2})$/);
    if (!m) return -1;
    var h = parseInt(m[1], 10);
    var mi = parseInt(m[2], 10);
    if (h < 0 || h > 23 || mi < 0 || mi > 59) return -1;
    return h * 60 + mi;
}

function normalizeTimeToken(raw) {
    var s = String(raw || "").trim().toLowerCase().replace(/\./g, ":");
    var m = s.match(/^(\d{1,2})(?::(\d{2}))?(am|pm)?$/);
    if (!m) return "";
    var h = parseInt(m[1], 10);
    var mi = m[2] !== undefined ? parseInt(m[2], 10) : 0;
    var ap = m[3] || "";
    if (ap === "pm" && h < 12) h += 12;
    if (ap === "am" && h === 12) h = 0;
    if (h < 0 || h > 23 || mi < 0 || mi > 59) return "";
    return pad2(h) + ":" + pad2(mi);
}

function decodeSlotMeta(note) {
    var s = String(note || "");
    if (s.indexOf("{\"__nova\":") !== 0) {
        return { text: s, from: "", until: "", archived: false, skip: [] };
    }
    try {
        var obj = JSON.parse(s);
        return {
            text: String(obj.t || ""),
            from: String(obj.f || ""),
            until: String(obj.u || ""),
            archived: !!obj.a,
            skip: Array.isArray(obj.s) ? obj.s : []
        };
    } catch (e) {
        return { text: s, from: "", until: "", archived: false, skip: [] };
    }
}

function encodeSlotMeta(text, meta) {
    var m = meta || {};
    var hasMeta = !!(m.from || m.until || m.archived || (m.skip && m.skip.length > 0));
    if (!hasMeta) return String(text || "");
    return JSON.stringify({
        __nova: 1,
        t: String(text || ""),
        f: String(m.from || ""),
        u: String(m.until || ""),
        a: m.archived ? 1 : 0,
        s: Array.isArray(m.skip) ? m.skip : []
    });
}

function slotMatchesDate(item, dateKey) {
    if (!item || item.kind !== "repeat") return false;
    var days = Array.isArray(item.days) ? item.days : [];
    var dt = parseDateKey(dateKey);
    var wd = (dt.getDay() + 6) % 7;
    if (days.indexOf(wd) === -1) return false;
    var meta = decodeSlotMeta(item.note);
    if (meta.archived) return false;
    if (meta.from && dateKey < meta.from) return false;
    if (meta.until && dateKey > meta.until) return false;
    if (meta.skip.indexOf(dateKey) !== -1) return false;
    return true;
}

function parseSpecialTitle(raw) {
    var s = String(raw || "").trim();
    var idx = s.indexOf("|");
    if (idx > 0 && idx <= 6) {
        return { emote: s.slice(0, idx).trim(), title: s.slice(idx + 1).trim() };
    }
    return { emote: "", title: s };
}

function parseSpecialDateInput(dateStr, yearStr) {
    var m = String(dateStr || "").trim().match(/^(\d{1,2})[\/\-](\d{1,2})$/);
    if (!m) return null;
    var d = parseInt(m[1], 10);
    var mo = parseInt(m[2], 10);
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    var check = new Date(2000, mo - 1, d);
    if (check.getMonth() !== mo - 1 || check.getDate() !== d) return null;
    var yr = String(yearStr || "").trim();
    if (yr && !/^\d{4}$/.test(yr)) return null;
    return { dateKey: "2000-" + pad2(mo) + "-" + pad2(d), year: yr };
}

function formatSpecialSummary(item, displayYear) {
    if (!item) return "";
    var dt = parseDateKey(item.date);
    var base = dt.getDate() + " " + SHORT_MONTHS[dt.getMonth()];
    var startYr = parseInt(String(item.note || "").trim(), 10);
    if (!isNaN(startYr) && startYr > 1900 && displayYear >= startYr) {
        var age = displayYear - startYr;
        return base + " · " + (age > 0 ? (age + "y") : "since " + startYr);
    }
    return base;
}

// O(N) pre-indexed lookup for month grid cells (replaces O(42 * N) scans)
function buildDateIndex(items, cells, defaultColor) {
    var list = Array.isArray(items) ? items : [];
    var dotsByDate = {};
    var specialsByDate = {};
    var repeats = [];
    var specials = [];

    for (var i = 0; i < list.length; i++) {
        var it = list[i];
        if (!it) continue;
        if (it.kind === "special") {
            specials.push(it);
        } else if (it.kind === "repeat") {
            repeats.push(it);
        } else if (it.date && it.start) {
            var dk = String(it.date);
            if (!dotsByDate[dk]) dotsByDate[dk] = [];
            if (dotsByDate[dk].length < 4) dotsByDate[dk].push(it.color || defaultColor || "");
        }
    }

    if (Array.isArray(cells)) {
        for (var c = 0; c < cells.length; c++) {
            var cell = cells[c];
            if (!cell) continue;
            var key = cell.key;
            var md = key.slice(5, 10);
            for (var s = 0; s < specials.length; s++) {
                var sp = specials[s];
                if (String(sp.date || "").slice(5, 10) === md) {
                    if (!specialsByDate[key]) specialsByDate[key] = [];
                    specialsByDate[key].push(sp);
                }
            }
            if (!dotsByDate[key] || dotsByDate[key].length < 4) {
                for (var r = 0; r < repeats.length; r++) {
                    if (slotMatchesDate(repeats[r], key)) {
                        if (!dotsByDate[key]) dotsByDate[key] = [];
                        if (dotsByDate[key].length < 4) dotsByDate[key].push(repeats[r].color || defaultColor || "");
                    }
                }
            }
        }
    }

    return { dotsByDate: dotsByDate, specialsByDate: specialsByDate };
}

function parseQuickTaskText(raw, defaultDateKey) {
    var txt = String(raw || "").trim();
    if (!txt) return null;
    var range = txt.match(/^(\d{1,2}(?::\d{2})?(?:am|pm)?)\s*[-–]\s*(\d{1,2}(?::\d{2})?(?:am|pm)?)\s+(.+)$/i);
    if (range) {
        var st = normalizeTimeToken(range[1]);
        var en = normalizeTimeToken(range[2]);
        return { date: defaultDateKey, start: st, end: en, title: range[3].trim() };
    }
    var single = txt.match(/^(\d{1,2}(?::\d{2})?(?:am|pm)?)\s+(.+)$/i);
    if (single) {
        var s = normalizeTimeToken(single[1]);
        if (s) return { date: defaultDateKey, start: s, end: "", title: single[2].trim() };
    }
    return { date: defaultDateKey, start: "", end: "", title: txt };
}

function validateParsedEvent(ev) {
    if (!ev || !String(ev.title || "").trim()) return "Enter a title";
    if (!isValidDateKey(ev.date)) return "Invalid date";
    if (ev.start && timeToMinutes(ev.start) < 0) return "Invalid start time";
    if (ev.end) {
        var sm = timeToMinutes(ev.start);
        var em = timeToMinutes(ev.end);
        if (em < 0) return "Invalid end time";
        if (sm >= 0 && em <= sm) return "End time must be after start";
    }
    return "";
}

// Connected-component overlap column assignment (Google Calendar style).
// Fixes cluster-wide `cols` propagation so every overlapping block shares exact width.
function computeTimelineLayout(rangeItems) {
    var items = (Array.isArray(rangeItems) ? rangeItems : []).map(function(it) {
        var sMin = timeToMinutes(it.start);
        var eMin = timeToMinutes(it.end);
        if (eMin <= sMin) eMin = Math.min(1440, sMin + 30);
        return { item: it, startMin: sMin, endMin: eMin, col: 0, cols: 1 };
    });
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
        active.push(cur);
        cluster.push(cur);
        if (cur.endMin > clusterEnd) clusterEnd = cur.endMin;
    }
    if (cluster.length > 0) flushCluster();
    return items;
}
