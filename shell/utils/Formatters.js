.pragma library

// Pure stateless formatting, path, HTML-escaping & heatmap level utilities.

function formatCpu(pct) {
    var v = Number(pct || 0);
    if (isNaN(v) || v < 0.05) return "0%";
    return (v >= 10 ? v.toFixed(0) : v.toFixed(1)) + "%";
}

function formatRam(kb) {
    var v = Number(kb || 0);
    if (isNaN(v) || v <= 0) return "0 MB";
    if (v >= 1048576) return (v / 1048576).toFixed(2) + " GB";
    return Math.max(1, Math.round(v / 1024)) + " MB";
}

function formatRateShort(bps) {
    var v = Number(bps || 0);
    if (isNaN(v) || v < 0) return "0 B/s";
    if (v >= 1073741824) return (v / 1073741824).toFixed(1) + " GB/s";
    if (v >= 1048576) {
        var mb = v / 1048576;
        return (mb >= 10 ? mb.toFixed(0) : mb.toFixed(1)) + " MB/s";
    }
    if (v >= 1024) return Math.round(v / 1024) + " KB/s";
    return Math.round(v) + " B/s";
}

function formatRateOrZero(bps) {
    var v = Number(bps || 0);
    if (isNaN(v) || v < 512) return "0";
    return formatRateShort(v);
}

function formatUptime(sec) {
    var s = Math.max(0, Math.floor(Number(sec || 0)));
    var d = Math.floor(s / 86400);
    var h = Math.floor((s % 86400) / 3600);
    var m = Math.floor((s % 3600) / 60);
    if (d > 0) return d + "d " + h + "h";
    if (h > 0) return h + "h " + m + "m";
    return m + "m";
}

function formatDurationMs(ms) {
    var v = Number(ms);
    if (!v || isNaN(v) || v < 0) return "";
    if (v < 1000) return Math.round(v) + "ms";
    var totalSec = v / 1000.0;
    if (totalSec < 9.95) return totalSec.toFixed(1) + "s";
    var roundedSec = Math.round(totalSec);
    if (roundedSec < 60) return roundedSec + "s";
    var m = Math.floor(roundedSec / 60);
    var rem = roundedSec % 60;
    if (m < 60) return rem > 0 ? (m + "m " + rem + "s") : (m + "m");
    var h = Math.floor(m / 60);
    var rm = m % 60;
    return rm > 0 ? (h + "h " + rm + "m") : (h + "h");
}

function formatCompactTokens(n) {
    var v = Number(n);
    if (!v || isNaN(v) || v < 0) return "0";
    if (v >= 1000000) return (v / 1000000).toFixed(1).replace(/\.0$/, "") + "M";
    if (v >= 1000) return Math.round(v / 1000) + "k";
    return String(Math.round(v));
}

function formatElapsed(startedAt, completedAt, nowMs) {
    if (!startedAt) return "";
    var t0 = Date.parse(String(startedAt));
    if (isNaN(t0)) return "";
    var t1 = completedAt ? Date.parse(String(completedAt)) : (nowMs || Date.now());
    if (isNaN(t1) || t1 < t0) return "";
    return formatDurationMs(t1 - t0);
}

function formatRelativeTime(isoOrMs, nowMs) {
    var t = typeof isoOrMs === "number" ? isoOrMs : Date.parse(String(isoOrMs || ""));
    if (isNaN(t) || t <= 0) return "";
    var diffSec = Math.max(0, Math.floor(((nowMs || Date.now()) - t) / 1000));
    if (diffSec < 60) return "just now";
    var diffMin = Math.floor(diffSec / 60);
    if (diffMin < 60) return diffMin + "m ago";
    var diffHr = Math.floor(diffMin / 60);
    if (diffHr < 24) return diffHr + "h ago";
    var diffDay = Math.floor(diffHr / 24);
    if (diffDay < 30) return diffDay + "d ago";
    return Math.floor(diffDay / 30) + "mo ago";
}

function formatRelativeTimeCompact(isoOrMs, nowMs) {
    var ts = typeof isoOrMs === "number" ? isoOrMs : Date.parse(String(isoOrMs || "").trim());
    if (isNaN(ts) || ts <= 0) return "";
    var diffSec = Math.max(0, Math.floor(((nowMs || Date.now()) - ts) / 1000));
    if (diffSec < 60) return "now";
    if (diffSec < 3600) return Math.floor(diffSec / 60) + "m";
    if (diffSec < 86400) return Math.floor(diffSec / 3600) + "h";
    var days = Math.floor(diffSec / 86400);
    if (days < 7) return days + "d";
    var d = new Date(ts);
    var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
    return months[d.getMonth()] + " " + d.getDate();
}

function formatMediaTime(sec) {
    var s = Math.max(0, Math.floor(Number(sec || 0)));
    var h = Math.floor(s / 3600);
    var m = Math.floor((s % 3600) / 60);
    var rem = s % 60;
    var ss = (rem < 10 ? "0" : "") + rem;
    if (h > 0) return h + ":" + (m < 10 ? "0" : "") + m + ":" + ss;
    return m + ":" + ss;
}

function basename(p) {
    var clean = String(p || "").replace(/[\/\\]+$/, "");
    if (!clean) return "";
    var idx = Math.max(clean.lastIndexOf("/"), clean.lastIndexOf("\\"));
    return idx >= 0 ? clean.slice(idx + 1) : clean;
}

function expandHome(raw, homeDir) {
    var s = String(raw || "");
    var h = String(homeDir || "");
    if (!h) return s;
    return s.replace(/^~(?=$|\/)/, h);
}

function escapeHtml(s) {
    return String(s || "")
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;");
}

// Heatmap intensity tiers: 0 (none), 1 (low), 2 (medium), 3 (high), 4 (critical)
function cpuHeatLevel(pct) {
    var v = Number(pct || 0);
    if (v >= 50) return 4;
    if (v >= 20) return 3;
    if (v >= 5) return 2;
    if (v >= 1) return 1;
    return 0;
}

function ramHeatLevel(kb) {
    var mb = Number(kb || 0) / 1024.0;
    if (mb >= 2048) return 4;
    if (mb >= 1024) return 3;
    if (mb >= 384) return 2;
    if (mb >= 128) return 1;
    return 0;
}

function diskHeatLevel(bps) {
    var v = Number(bps || 0);
    if (v < 51200) return 0; // < 50 KB/s stays transparent
    if (v >= 20971520) return 4;
    if (v >= 5242880) return 3;
    if (v >= 524288) return 2;
    return 1;
}

function netHeatLevel(bps) {
    var v = Number(bps || 0);
    if (v < 1024) return 0;
    if (v >= 5242880) return 4;
    if (v >= 1048576) return 3;
    if (v >= 102400) return 2;
    return 1;
}

function gpuHeatLevel(pct) {
    var v = Number(pct || 0);
    if (v >= 45) return 4;
    if (v >= 18) return 3;
    if (v >= 4) return 2;
    if (v >= 0.5) return 1;
    return 0;
}
