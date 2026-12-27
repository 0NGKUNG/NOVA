.pragma library

// Pure history & spike snapshot helpers for NOVA Monitor (TaskMonitor + MonitorFocusView).
// Compatible with both Qt 6 V4 QML JS engine and Node.js test harness (no Intl / ES2022+).

var HISTORY_MAX = 60;

function pad2(n) {
    var v = Math.floor(Number(n) || 0);
    return v < 10 ? ("0" + v) : String(v);
}

function formatTimeLabel(tsMs) {
    var d = new Date(Number(tsMs) || 0);
    return pad2(d.getHours()) + ":" + pad2(d.getMinutes()) + ":" + pad2(d.getSeconds());
}

function formatShortRate(bps) {
    var v = Math.max(0, Number(bps) || 0);
    if (v >= 1048576) {
        var mb = v / 1048576.0;
        return (mb >= 10 ? mb.toFixed(0) : mb.toFixed(1)) + " MB/s";
    }
    if (v >= 1024) {
        return Math.round(v / 1024.0) + " KB/s";
    }
    return Math.round(v) + " B/s";
}

function formatRamKb(kb) {
    var v = Math.max(0, Number(kb) || 0);
    if (v >= 1048576) {
        return (v / 1048576.0).toFixed(2) + " GB";
    }
    return Math.round(v / 1024.0) + " MB";
}

function extractTopConsumers(procs, limit) {
    var maxN = Math.max(1, Number(limit) || 5);
    var src = Array.isArray(procs) ? procs : [];

    var cpuList = [];
    var memList = [];
    var diskList = [];
    var netList = [];
    var gpuList = [];

    for (var i = 0; i < src.length; i++) {
        var p = src[i];
        if (!p) continue;
        var pid = Number(p.pid) || 0;
        var comm = String(p.comm || p.name || ("pid " + pid));
        var cpu = Number(p.cpu) || 0;
        var rssKb = Number(p.rssKb) || 0;
        var diskBps = (Number(p.diskReadBps) || 0) + (Number(p.diskWriteBps) || 0);
        var netBps = (Number(p.netRxBps) || 0) + (Number(p.netTxBps) || 0);
        var gpu = Number(p.gpu) || 0;
        var vramKb = Number(p.vramKb) || 0;

        if (cpu > 0.05) {
            cpuList.push({
                pid: pid,
                comm: comm,
                val: cpu,
                pct: Math.min(100, cpu),
                label: (cpu < 10 ? cpu.toFixed(1) : String(Math.round(cpu))) + "%"
            });
        }
        if (rssKb > 0) {
            memList.push({
                pid: pid,
                comm: comm,
                val: rssKb,
                pct: 0,
                label: formatRamKb(rssKb)
            });
        }
        if (diskBps > 0) {
            diskList.push({
                pid: pid,
                comm: comm,
                val: diskBps,
                pct: 0,
                label: formatShortRate(diskBps)
            });
        }
        if (netBps > 0) {
            netList.push({
                pid: pid,
                comm: comm,
                val: netBps,
                pct: 0,
                label: formatShortRate(netBps)
            });
        }
        if (gpu > 0 || vramKb > 0) {
            var gLbl = (gpu > 0 ? gpu.toFixed(1) + "%" : "0%");
            if (vramKb > 0) gLbl += " · " + Math.round(vramKb / 1024.0) + " MB";
            gpuList.push({
                pid: pid,
                comm: comm,
                val: gpu,
                vramKb: vramKb,
                pct: Math.min(100, gpu),
                label: gLbl
            });
        }
    }

    cpuList.sort(function(a, b) { return b.val - a.val; });
    memList.sort(function(a, b) { return b.val - a.val; });
    diskList.sort(function(a, b) { return b.val - a.val; });
    netList.sort(function(a, b) { return b.val - a.val; });
    gpuList.sort(function(a, b) {
        if (b.val !== a.val) return b.val - a.val;
        return (b.vramKb || 0) - (a.vramKb || 0);
    });

    var gpuSliced = gpuList.slice(0, maxN);
    var peakGpu = gpuSliced.length > 0 ? Number(gpuSliced[0].val || 0) : 0;
    var peakVram = 0;
    for (var gi = 0; gi < gpuSliced.length; gi++) {
        if ((gpuSliced[gi].vramKb || 0) > peakVram) peakVram = gpuSliced[gi].vramKb;
    }
    for (var gj = 0; gj < gpuSliced.length; gj++) {
        var gItem = gpuSliced[gj];
        if (peakGpu > 0) {
            gItem.pct = gItem.val > 0
                ? Math.max(6, Math.min(100, Math.round((gItem.val / peakGpu) * 100)))
                : 0;
        } else if (peakVram > 0 && (gItem.vramKb || 0) > 0) {
            gItem.pct = Math.max(4, Math.min(100, Math.round((gItem.vramKb / peakVram) * 100)));
        } else {
            gItem.pct = 0;
        }
    }

    function normalizeRelative(arr) {
        var sliced = arr.slice(0, maxN);
        var peak = sliced.length > 0 ? Number(sliced[0].val || 0) : 0;
        if (peak > 0) {
            for (var j = 0; j < sliced.length; j++) {
                sliced[j].pct = Math.max(4, Math.min(100, (Number(sliced[j].val || 0) / peak) * 100.0));
            }
        }
        return sliced;
    }

    return {
        cpu: cpuList.slice(0, maxN),
        memory: normalizeRelative(memList),
        disk: normalizeRelative(diskList),
        network: normalizeRelative(netList),
        gpu: gpuSliced
    };
}

function isSpikeSample(entry) {
    if (!entry) return false;
    return (Number(entry.cpu) || 0) >= 30
        || (Number(entry.gpu) || 0) >= 35
        || (Number(entry.diskMb) || 0) >= 12
        || (Number(entry.netKb) || 0) >= 2048
        || (Number(entry.ram) || 0) >= 80;
}

function metricValueForEntry(entry, metric) {
    if (!entry) return 0;
    if (metric === "cpu") return Number(entry.cpu) || 0;
    if (metric === "memory") return Number(entry.ram) || 0;
    if (metric === "disk") return Number(entry.diskMb) || 0;
    if (metric === "network") return Number(entry.netKb) || 0;
    if (metric === "gpu") return Number(entry.gpu) || 0;
    return 0;
}

function findSnapshotForIndex(metaList, idx) {
    if (!Array.isArray(metaList) || idx < 0 || idx >= metaList.length) {
        return { entry: null, snapEntry: null, exact: false, offset: -1 };
    }
    var entry = metaList[idx];
    if (entry && entry.hasTop && entry.top) {
        return { entry: entry, snapEntry: entry, exact: true, offset: 0 };
    }
    var maxDist = Math.max(idx, metaList.length - 1 - idx);
    for (var d = 1; d <= maxDist; d++) {
        var left = idx - d;
        if (left >= 0 && metaList[left] && metaList[left].hasTop && metaList[left].top) {
            return { entry: entry, snapEntry: metaList[left], exact: false, offset: d };
        }
        var right = idx + d;
        if (right < metaList.length && metaList[right] && metaList[right].hasTop && metaList[right].top) {
            return { entry: entry, snapEntry: metaList[right], exact: false, offset: d };
        }
    }
    return { entry: entry, snapEntry: null, exact: false, offset: -1 };
}

function minSpikeThreshold(metric) {
    if (metric === "cpu") return 15;
    if (metric === "memory") return 50;
    if (metric === "gpu") return 15;
    if (metric === "disk") return 2;
    if (metric === "network") return 256;
    return 15;
}

function topSpikesForMetric(metaList, metric, maxCount) {
    var limit = Math.max(1, Number(maxCount) || 3);
    if (!Array.isArray(metaList) || metaList.length === 0) return [];
    var minVal = minSpikeThreshold(metric);
    var candidates = [];
    for (var i = 0; i < metaList.length; i++) {
        var e = metaList[i];
        if (!e || !e.hasTop || !e.top) continue;
        var val = metricValueForEntry(e, metric);
        if (val >= minVal) {
            candidates.push({
                index: i,
                timeLabel: String(e.timeLabel || ""),
                value: val
            });
        }
    }
    candidates.sort(function(a, b) {
        if (b.value !== a.value) return b.value - a.value;
        return b.index - a.index;
    });

    var picked = [];
    for (var j = 0; j < candidates.length && picked.length < limit; j++) {
        var cand = candidates[j];
        var tooClose = false;
        for (var k = 0; k < picked.length; k++) {
            if (Math.abs(picked[k].index - cand.index) < 4) {
                tooClose = true;
                break;
            }
        }
        if (!tooClose) picked.push(cand);
    }
    return picked;
}

function indexFromX(x, width, count, maxPts) {
    var n = Number(count) || 0;
    var w = Number(width) || 0;
    var cap = Number(maxPts) || HISTORY_MAX;
    if (n < 1 || w <= 0) return -1;
    if (n === 1) return 0;
    var stepX = w / Math.max(1, cap - 1);
    var startX = Math.max(0, w - (n - 1) * stepX);
    var px = Number(x);
    if (!isFinite(px)) return -1;
    var rawIdx = Math.round((px - startX) / stepX);
    if (rawIdx < 0) return 0;
    if (rawIdx >= n) return n - 1;
    return rawIdx;
}

function findIndexByTs(metaList, tsMs) {
    var target = Number(tsMs) || 0;
    if (!Array.isArray(metaList) || target <= 0) return -1;
    for (var i = 0; i < metaList.length; i++) {
        var e = metaList[i];
        if (e && Number(e.tsMs) === target) return i;
    }
    return -1;
}

function updateAnomalyTracker(tracker, procs, nowMs) {
    var prevState = tracker || {};
    var nextState = {};
    var badges = {};
    var ts = Number(nowMs) || 0;
    var list = Array.isArray(procs) ? procs : [];

    for (var i = 0; i < list.length; i++) {
        var p = list[i];
        if (!p || !p.pid) continue;
        var rssKb = Number(p.rssKb) || 0;
        if (rssKb <= 0) continue;

        var key = String(p.pid);
        var prev = prevState[key];
        var ramSamples = (prev && Array.isArray(prev.ramSamples)) ? prev.ramSamples.slice() : [];
        var hotTicks = (prev && prev.hotTicks) ? Number(prev.hotTicks) : 0;
        var ioTicks = (prev && prev.ioTicks) ? Number(prev.ioTicks) : 0;

        var lastRam = ramSamples.length > 0 ? ramSamples[ramSamples.length - 1] : null;
        if (!lastRam || (ts - lastRam.ts) >= 5000) {
            ramSamples.push({ ts: ts, kb: rssKb });
            if (ramSamples.length > 8) ramSamples = ramSamples.slice(ramSamples.length - 8);
        }

        var cpu = Number(p.cpu) || 0;
        var gpu = Number(p.gpu) || 0;
        hotTicks = (cpu >= 65 || gpu >= 65) ? (hotTicks + 1) : 0;

        var ioBps = (Number(p.diskReadBps) || 0) + (Number(p.diskWriteBps) || 0);
        ioTicks = (ioBps >= 26214400) ? (ioTicks + 1) : 0;

        nextState[key] = { ramSamples: ramSamples, hotTicks: hotTicks, ioTicks: ioTicks };

        var isLeak = false;
        if (ramSamples.length >= 5) {
            var tail = ramSamples.slice(ramSamples.length - 5);
            var nonDec = true;
            var strictInc = 0;
            for (var s = 1; s < tail.length; s++) {
                if (tail[s].kb < tail[s - 1].kb) {
                    nonDec = false;
                    break;
                }
                if (tail[s].kb > tail[s - 1].kb) strictInc += 1;
            }
            var baseKb = tail[0].kb;
            var deltaKb = tail[tail.length - 1].kb - baseKb;
            if (nonDec && strictInc >= 3 && deltaKb >= 32768 && baseKb > 0 && (deltaKb / baseKb) >= 0.08) {
                isLeak = true;
            }
        }

        if (hotTicks >= 4) badges[key] = "HOT";
        else if (isLeak) badges[key] = "LEAK";
        else if (ioTicks >= 3) badges[key] = "IO";
    }

    return { state: nextState, badges: badges };
}
