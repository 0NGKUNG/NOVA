.pragma library

// Pure-JS telemetry formatting, sorting & unified process-tree model builder for AppsTab.
// Zero Qt/QML globals and zero hex colors; runs identically in Qt 6 V4 and Node.js.

function numOr(v, fb) {
    var n = Number(v);
    return isFinite(n) ? n : fb;
}

function formatCpu(pct) {
    var v = Number(pct || 0);
    if (v < 0.05) return "0%";
    return (v >= 10 ? v.toFixed(0) : v.toFixed(1)) + "%";
}

function formatRam(kb) {
    var v = Number(kb || 0);
    if (v <= 0) return "0 MB";
    if (v >= 1048576) return (v / 1048576).toFixed(2) + " GB";
    return Math.max(1, Math.round(v / 1024)) + " MB";
}

function formatRateShort(bps) {
    var v = Number(bps || 0);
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
    if (v < 512) return "0";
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

function makeRow(o) {
    return {
        rowKey: String(o.rowKey || ""),
        rowKind: String(o.rowKind || "proc"),
        isTray: Boolean(o.isTray),
        hasKids: Boolean(o.hasKids),
        title: String(o.title || ""),
        subtitle: String(o.subtitle || ""),
        iconSrc: String(o.iconSrc || ""),
        badge: String(o.badge || ""),
        anomaly: String(o.anomaly || ""),
        winAddr: String(o.winAddr || ""),
        pid: Math.trunc(numOr(o.pid, 0)),
        state: String(o.state || "S"),
        treeCount: Math.trunc(numOr(o.treeCount, 0)),
        cpu: numOr(o.cpu, -1),
        rssKb: numOr(o.rssKb, 0),
        diskBps: numOr(o.diskBps, 0),
        netBps: numOr(o.netBps, 0),
        netRxBps: numOr(o.netRxBps, 0),
        netTxBps: numOr(o.netTxBps, 0),
        gpu: numOr(o.gpu, -1),
        vramKb: numOr(o.vramKb, 0),
        comm: String(o.comm || ""),
        sectionCount: Math.trunc(numOr(o.sectionCount, 0))
    };
}

function sameRow(a, b) {
    if (!a || !b) return false;
    return a.rowKey === b.rowKey
        && a.rowKind === b.rowKind
        && a.pid === b.pid
        && a.title === b.title
        && a.badge === b.badge
        && a.anomaly === b.anomaly
        && a.state === b.state
        && a.treeCount === b.treeCount
        && a.cpu === b.cpu
        && a.rssKb === b.rssKb
        && a.diskBps === b.diskBps
        && a.netBps === b.netBps
        && a.gpu === b.gpu
        && a.vramKb === b.vramKb
        && a.sectionCount === b.sectionCount;
}

function cmpRows(a, b, sortBy, sortAsc) {
    var dir = sortAsc ? 1 : -1;
    if (sortBy === "name") {
        var na = String(a.title || a.comm || "").toLowerCase();
        var nb = String(b.title || b.comm || "").toLowerCase();
        return na.localeCompare(nb) * dir;
    }
    if (sortBy === "ram") return (a.rssKb - b.rssKb) * dir;
    if (sortBy === "disk") return (a.diskBps - b.diskBps) * dir;
    if (sortBy === "net") return (a.netBps - b.netBps) * dir;
    if (sortBy === "gpu") {
        var gd = a.gpu - b.gpu;
        if (Math.abs(gd) > 0.05) return gd * dir;
        return (a.vramKb - b.vramKb) * dir;
    }
    var cd = a.cpu - b.cpu;
    if (Math.abs(cd) > 0.05) return cd * dir;
    return (a.rssKb - b.rssKb) * dir;
}

function buildUnifiedRows(opts) {
    var o = opts || {};
    var q = String(o.filterText || "").trim().toLowerCase();
    var tree = o.pidTreeStats || {};
    var sortBy = String(o.sortBy || "cpu");
    var sortAsc = !!o.sortAsc;
    var groupAppsOpen = o.groupAppsOpen !== false;
    var groupBgOpen = o.groupBgOpen !== false;
    var expandedAppPids = o.expandedAppPids || {};
    var anomalies = o.anomalies || {};
    var selectedRowKey = String(o.selectedRowKey || "");

    function pickAnomaly(pids) {
        var rank = { HOT: 3, LEAK: 2, IO: 1 };
        var best = "";
        var bestR = 0;
        for (var p = 0; p < pids.length; p++) {
            var b = anomalies[String(pids[p])] || "";
            var r = rank[b] || 0;
            if (r > bestR) {
                bestR = r;
                best = b;
            }
        }
        return best;
    }
    var srcWins = Array.isArray(o.windows) ? o.windows : [];
    var srcTrays = Array.isArray(o.trays) ? o.trays : [];
    var srcProcs = Array.isArray(o.processes) ? o.processes : [];

    var ownedPids = {};
    var apps = [];
    var treePids = {};
    var appCpu = 0, appRam = 0, appDisk = 0, appNet = 0, appGpu = 0;

    // 1. Window rows aggregated by process tree
    for (var i = 0; i < srcWins.length; i++) {
        var w = srcWins[i];
        if (!w || !w.title) continue;
        var wsId = numOr(w.wsId, 0);
        var pid = numOr(w.pid, 0);
        var cls = String(w.cls || "");
        var title = String(w.title || "");
        var ts = (pid > 0 && tree[String(pid)]) ? tree[String(pid)] : null;
        if (wsId <= 0 && !ts) continue;
        if (!cls && !ts) continue;
        if (pid > 0 && ownedPids[String(pid)] && !ts && !cls) continue;

        var pids = (ts && Array.isArray(ts.pids)) ? ts.pids : (pid > 0 ? [pid] : []);
        for (var p = 0; p < pids.length; p++) ownedPids[String(pids[p])] = true;
        var rawKids = (ts && Array.isArray(ts.children)) ? ts.children : [];
        var kids = q ? rawKids : rawKids.filter(function(ch) {
            var cm = String((ch && ch.comm) || "").toLowerCase();
            return cm !== "kitten";
        });
        var badge = wsId > 0 ? ("WS " + wsId) : "";

        if (q) {
            var hay = (title + " " + cls + " " + badge + " " + String(pid)).toLowerCase();
            var kidHit = false;
            for (var c = 0; c < kids.length; c++) {
                if (String((kids[c] && kids[c].comm) || "").toLowerCase().indexOf(q) !== -1) {
                    kidHit = true;
                    break;
                }
            }
            if (hay.indexOf(q) === -1 && !kidHit) continue;
        }

        var rk = String(w.rowKey || ("win:" + (w.winAddr || (String(pid) + ":" + i))));
        treePids[rk] = pids;
        var diskB = ts ? (numOr(ts.diskReadBps, 0) + numOr(ts.diskWriteBps, 0)) : 0;
        var netRxB = ts ? numOr(ts.netRxBps, 0) : 0;
        var netTxB = ts ? numOr(ts.netTxBps, 0) : 0;
        var netB = netRxB + netTxB;
        var cPct = ts ? numOr(ts.cpu, 0) : -1;
        var rKb = ts ? numOr(ts.rssKb, 0) : 0;
        var gPct = ts ? numOr(ts.gpu, 0) : -1;
        if (cPct > 0) appCpu += cPct;
        appRam += rKb;
        appDisk += diskB;
        appNet += netB;
        if (gPct > 0) appGpu += gPct;

        apps.push({
            row: makeRow({
                rowKey: rk,
                rowKind: "app",
                isTray: false,
                hasKids: kids.length > 0,
                title: title,
                subtitle: cls || "Window",
                iconSrc: String(w.iconSrc || ""),
                badge: badge,
                anomaly: pickAnomaly(pids),
                winAddr: String(w.winAddr || ""),
                pid: pid,
                treeCount: ts ? numOr(ts.count, 1) : 1,
                cpu: cPct,
                rssKb: rKb,
                diskBps: diskB,
                netBps: netB,
                netRxBps: netRxB,
                netTxBps: netTxB,
                gpu: gPct,
                vramKb: ts ? numOr(ts.vramKb, 0) : 0
            }),
            children: kids
        });
    }

    // 2. Tray apps with exact PID matching against running processes
    var trayRows = [];
    for (var j = 0; j < srcTrays.length; j++) {
        var tr = srcTrays[j];
        if (!tr) continue;
        var rawId = String(tr.rawId || "");
        var label = String(tr.label || rawId || "Tray App");
        if (q && (label + " tray " + rawId).toLowerCase().indexOf(q) === -1) continue;
        var trk = String(tr.rowKey || ("tray:" + rawId + ":" + j));
        var idKey = rawId.toLowerCase().replace(/\s+/g, "");
        var titleKey = label.toLowerCase().replace(/\s+/g, "");
        var mainPid = 0;
        var mainState = "S";
        var matchedPids = [];
        if (idKey.length >= 2) {
            for (var tp = 0; tp < srcProcs.length; tp++) {
                var prt = srcProcs[tp];
                if (!prt || !prt.pid) continue;
                var cm = String(prt.comm || "").toLowerCase();
                if (cm === idKey || cm === titleKey) {
                    matchedPids.push(prt.pid);
                    if (mainPid === 0) {
                        mainPid = prt.pid;
                        mainState = prt.state || "S";
                    }
                }
            }
            if (mainPid === 0 && matchedPids.length > 0) mainPid = matchedPids[0];
        }
        treePids[trk] = matchedPids;
        trayRows.push({
            row: makeRow({
                rowKey: trk,
                rowKind: "app",
                isTray: true,
                pid: mainPid,
                state: mainState,
                title: label,
                subtitle: rawId || "System Tray",
                iconSrc: String(tr.iconSrc || ""),
                badge: "Tray",
                anomaly: pickAnomaly(matchedPids),
                cpu: -1,
                gpu: -1
            }),
            children: []
        });
    }

    apps.sort(function(a, b) { return cmpRows(a.row, b.row, sortBy, sortAsc); });
    var allApps = apps.concat(trayRows);

    // 3. Background processes (excluding window-owned PIDs when unfiltered), grouped by comm
    var bgByComm = {};
    var bgCommOrder = [];
    var bgCpu = 0, bgRam = 0, bgDisk = 0, bgNet = 0, bgGpu = 0;
    for (var k = 0; k < srcProcs.length; k++) {
        var pr = srcProcs[k];
        if (!pr) continue;
        if (!q && ownedPids[String(pr.pid)]) continue;
        if (q && String(pr.comm || "").toLowerCase().indexOf(q) === -1 && String(pr.pid || "").indexOf(q) === -1) continue;
        var pDisk = numOr(pr.diskReadBps, 0) + numOr(pr.diskWriteBps, 0);
        var pRx = numOr(pr.netRxBps, 0);
        var pTx = numOr(pr.netTxBps, 0);
        var pNet = pRx + pTx;
        var comm = String(pr.comm || "process");
        bgCpu += numOr(pr.cpu, 0);
        bgRam += numOr(pr.rssKb, 0);
        bgDisk += pDisk;
        bgNet += pNet;
        bgGpu += numOr(pr.gpu, 0);
        var member = makeRow({
            rowKey: "proc:" + String(pr.pid),
            rowKind: "proc",
            pid: pr.pid,
            state: pr.state || "S",
            comm: comm,
            anomaly: anomalies[String(pr.pid)] || "",
            cpu: numOr(pr.cpu, 0),
            rssKb: numOr(pr.rssKb, 0),
            diskBps: pDisk,
            netBps: pNet,
            netRxBps: pRx,
            netTxBps: pTx,
            gpu: numOr(pr.gpu, 0),
            vramKb: numOr(pr.vramKb, 0)
        });
        if (!bgByComm[comm]) {
            bgByComm[comm] = [];
            bgCommOrder.push(comm);
        }
        bgByComm[comm].push(member);
    }

    var bgGroups = [];
    for (var gi = 0; gi < bgCommOrder.length; gi++) {
        var gComm = bgCommOrder[gi];
        var members = bgByComm[gComm];
        members.sort(function(a, b) { return cmpRows(a, b, sortBy, sortAsc); });
        if (members.length === 1) {
            bgGroups.push({ row: members[0], children: [] });
        } else {
            var sumCpu = 0, sumRssKb = 0, sumDiskBps = 0, sumNetRxBps = 0, sumNetTxBps = 0, sumGpu = 0, sumVramKb = 0;
            var groupPids = [];
            for (var mi = 0; mi < members.length; mi++) {
                var mb = members[mi];
                groupPids.push(mb.pid);
                sumCpu += numOr(mb.cpu, 0);
                sumRssKb += numOr(mb.rssKb, 0);
                sumDiskBps += numOr(mb.diskBps, 0);
                sumNetRxBps += numOr(mb.netRxBps, 0);
                sumNetTxBps += numOr(mb.netTxBps, 0);
                sumGpu += numOr(mb.gpu, 0);
                sumVramKb += numOr(mb.vramKb, 0);
            }
            var gk = "procgrp:" + gComm;
            treePids[gk] = groupPids;
            bgGroups.push({
                row: makeRow({
                    rowKey: gk,
                    rowKind: "proc",
                    hasKids: true,
                    treeCount: members.length,
                    pid: members[0].pid,
                    state: members[0].state,
                    comm: gComm,
                    anomaly: pickAnomaly(groupPids),
                    cpu: sumCpu,
                    rssKb: sumRssKb,
                    diskBps: sumDiskBps,
                    netBps: sumNetRxBps + sumNetTxBps,
                    netRxBps: sumNetRxBps,
                    netTxBps: sumNetTxBps,
                    gpu: sumGpu,
                    vramKb: sumVramKb
                }),
                children: members
            });
        }
    }
    bgGroups.sort(function(a, b) { return cmpRows(a.row, b.row, sortBy, sortAsc); });
    var trimmedBg = bgGroups.slice(0, 75);

    var rows = [];
    if (allApps.length > 0) {
        rows.push(makeRow({
            rowKey: "sec:APPS",
            rowKind: "section",
            title: "Apps",
            sectionCount: allApps.length,
            cpu: Math.min(100, appCpu),
            rssKb: appRam,
            diskBps: appDisk,
            netBps: appNet,
            gpu: Math.min(100, appGpu)
        }));
        if (groupAppsOpen) {
            for (var ai = 0; ai < allApps.length; ai++) {
                var entry = allApps[ai];
                var ar = entry.row;
                rows.push(ar);
                if (!ar.isTray && ar.pid > 0 && expandedAppPids[String(ar.pid)] && entry.children.length > 0) {
                    for (var ci = 0; ci < entry.children.length; ci++) {
                        var ch = entry.children[ci];
                        rows.push(makeRow({
                            rowKey: "child:" + String(ar.pid) + ":" + String(ch.pid),
                            rowKind: "child",
                            pid: ch.pid,
                            state: ch.state || "S",
                            comm: ch.comm || "process",
                            anomaly: anomalies[String(ch.pid)] || "",
                            cpu: numOr(ch.cpu, 0),
                            rssKb: numOr(ch.rssKb, 0),
                            diskBps: numOr(ch.diskReadBps, 0) + numOr(ch.diskWriteBps, 0),
                            netBps: numOr(ch.netRxBps, 0) + numOr(ch.netTxBps, 0),
                            netRxBps: numOr(ch.netRxBps, 0),
                            netTxBps: numOr(ch.netTxBps, 0),
                            gpu: numOr(ch.gpu, 0),
                            vramKb: numOr(ch.vramKb, 0)
                        }));
                    }
                }
            }
        }
    }
    if (trimmedBg.length > 0) {
        rows.push(makeRow({
            rowKey: "sec:BACKGROUND",
            rowKind: "section",
            title: "Background processes",
            sectionCount: bgGroups.length,
            cpu: Math.min(100, bgCpu),
            rssKb: bgRam,
            diskBps: bgDisk,
            netBps: bgNet,
            gpu: Math.min(100, bgGpu)
        }));
        if (groupBgOpen) {
            for (var bi = 0; bi < trimmedBg.length; bi++) {
                var bgEntry = trimmedBg[bi];
                rows.push(bgEntry.row);
                if (bgEntry.children.length > 1 && expandedAppPids["bg:" + bgEntry.row.comm]) {
                    for (var bci = 0; bci < bgEntry.children.length; bci++) {
                        var bch = bgEntry.children[bci];
                        rows.push(makeRow({
                            rowKey: "procchild:" + bgEntry.row.comm + ":" + String(bch.pid),
                            rowKind: "child",
                            pid: bch.pid,
                            state: bch.state || "S",
                            comm: bch.comm || "process",
                            anomaly: bch.anomaly || "",
                            cpu: numOr(bch.cpu, 0),
                            rssKb: numOr(bch.rssKb, 0),
                            diskBps: numOr(bch.diskBps, 0),
                            netBps: numOr(bch.netBps, 0),
                            netRxBps: numOr(bch.netRxBps, 0),
                            netTxBps: numOr(bch.netTxBps, 0),
                            gpu: numOr(bch.gpu, 0),
                            vramKb: numOr(bch.vramKb, 0)
                        }));
                    }
                }
            }
        }
    }

    var selectedRowInfo = null;
    if (selectedRowKey.length > 0) {
        for (var si = 0; si < rows.length; si++) {
            if (rows[si].rowKey === selectedRowKey) {
                var sr = rows[si];
                selectedRowInfo = {
                    kind: sr.rowKind,
                    pid: sr.pid,
                    name: sr.rowKind === "app" ? sr.title : sr.comm,
                    badge: sr.badge,
                    anomaly: sr.anomaly,
                    winAddr: sr.winAddr,
                    isTray: sr.isTray,
                    state: sr.state,
                    cpu: sr.cpu,
                    rssKb: sr.rssKb,
                    diskBps: sr.diskBps,
                    netBps: sr.netBps,
                    netRxBps: sr.netRxBps,
                    netTxBps: sr.netTxBps,
                    gpu: sr.gpu,
                    vramKb: sr.vramKb
                };
                break;
            }
        }
    }

    return {
        rows: rows,
        treePids: treePids,
        selectedRowInfo: selectedRowInfo
    };
}
