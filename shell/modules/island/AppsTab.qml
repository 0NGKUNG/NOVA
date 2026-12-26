import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.SystemTray
import "../../config"
import "../../services"
import "./tasks"

// NOVA Task Manager v2 (Argus-inspired, NOVA Catppuccin Frosted Glass, native C nova-sysmon backend)
Item {
    id: root

    readonly property int preferredWidth: 1060
    readonly property int preferredHeight: 580
    property var panelWindow: null

    // View & UI state
    property string subView: "processes" // "processes" | "performance" | "services" | "connections" | "startup"
    property string sortBy: "cpu"        // "cpu" | "ram" | "disk" | "gpu" | "name"
    property bool sortAsc: false
    property string filterText: ""
    property bool inspectorOpen: true
    property bool groupAppsOpen: true
    property bool groupBgOpen: true
    property bool expandedAppsReady: false
    property var expandedAppPids: ({})
    property bool paused: TaskMonitor.paused
    property bool listMoving: TaskMonitor.listMoving
    property int sampleIntervalMs: TaskMonitor.sampleIntervalMs
    property string confirmKillKey: ""

    onPausedChanged: TaskMonitor.paused = root.paused
    onListMovingChanged: TaskMonitor.listMoving = root.listMoving

    // Selection & inspector
    property string selectedRowKey: ""
    property var selectedRowInfo: ({})
    readonly property var inspectData: TaskMonitor.inspectData
    property var appPayloads: ({})
    property var appTreePids: ({})

    // Telemetry state (bound directly to persistent TaskMonitor singleton -> instant Frame 0!)
    readonly property var staticInfo: TaskMonitor.staticInfo
    readonly property real cpuPct: TaskMonitor.cpuPct
    readonly property real cpuGhz: TaskMonitor.cpuGhz
    readonly property int tempC: TaskMonitor.tempC
    readonly property int nvmeTempC: TaskMonitor.nvmeTempC
    readonly property var corePcts: TaskMonitor.corePcts

    readonly property real ramUsedGb: TaskMonitor.ramUsedGb
    readonly property real ramTotalGb: TaskMonitor.ramTotalGb
    readonly property real ramPct: TaskMonitor.ramPct
    readonly property real cachedGb: TaskMonitor.cachedGb
    readonly property real swapUsedGb: TaskMonitor.swapUsedGb
    readonly property real swapTotalGb: TaskMonitor.swapTotalGb

    readonly property real diskReadBps: TaskMonitor.diskReadBps
    readonly property real diskWriteBps: TaskMonitor.diskWriteBps
    readonly property real diskActivePct: TaskMonitor.diskActivePct

    readonly property real netRxBps: TaskMonitor.netRxBps
    readonly property real netTxBps: TaskMonitor.netTxBps
    readonly property int wifiSignalPct: TaskMonitor.wifiSignalPct

    readonly property real gpuPct: TaskMonitor.gpuPct
    readonly property int gpuCurMhz: TaskMonitor.gpuCurMhz
    readonly property int gpuMaxMhz: TaskMonitor.gpuMaxMhz
    readonly property real gpuVramKb: TaskMonitor.gpuVramKb
    readonly property string gpuDriver: TaskMonitor.gpuDriver

    readonly property int batPct: TaskMonitor.batPct
    readonly property real batWatts: TaskMonitor.batWatts
    readonly property string batStatus: TaskMonitor.batStatus
    readonly property real uptimeSec: TaskMonitor.uptimeSec
    readonly property int threadsTotal: TaskMonitor.threadsTotal
    readonly property int procsTotal: TaskMonitor.procsTotal

    readonly property var processes: TaskMonitor.processes
    readonly property var pidTreeStats: TaskMonitor.pidTreeStats
    readonly property var topGpuProcs: TaskMonitor.topGpuProcs

    // Persistent 36-sample sparkline histories
    readonly property var cpuHist: TaskMonitor.cpuHist
    readonly property var ramHist: TaskMonitor.ramHist
    readonly property var gpuHist: TaskMonitor.gpuHist
    readonly property var diskHist: TaskMonitor.diskHist
    readonly property var diskReadHist: TaskMonitor.diskReadHist
    readonly property var diskWriteHist: TaskMonitor.diskWriteHist
    readonly property var netHist: TaskMonitor.netHist
    readonly property var netRxHist: TaskMonitor.netRxHist
    readonly property var netTxHist: TaskMonitor.netTxHist
    readonly property int historyTick: TaskMonitor.historyTick

    // Lazy extra views state (0 cost until visited)
    property string serviceScope: "user"
    property var servicesItems: []
    property var connectionsItems: []
    property var startupItems: []
    property string extraStatusMsg: ""

    readonly property int windowTrayEpoch: Hyprland.toplevels.values.length * 1000 + SystemTray.items.values.length
    readonly property string extraScript: Quickshell.env("HOME") + "/.config/quickshell/nova/scripts/nova-sysmon-extra.py"

    ListModel { id: unifiedModel }

    // -------- Formatters & Heatmap helpers --------
    function pushHist(arr, val) {
        const next = arr.slice(-35);
        next.push(val);
        return next;
    }

    function numOr(v, fb) {
        const n = Number(v);
        return isFinite(n) ? n : fb;
    }

    function formatCpu(pct) {
        const v = Number(pct || 0);
        if (v < 0.05) return "0%";
        return (v >= 10 ? v.toFixed(0) : v.toFixed(1)) + "%";
    }

    function formatRam(kb) {
        const v = Number(kb || 0);
        if (v <= 0) return "0 MB";
        if (v >= 1048576) return (v / 1048576).toFixed(2) + " GB";
        return Math.max(1, Math.round(v / 1024)) + " MB";
    }

    function formatRateShort(bps) {
        const v = Number(bps || 0);
        if (v >= 1073741824) return (v / 1073741824).toFixed(1) + " GB/s";
        if (v >= 1048576) {
            const mb = v / 1048576;
            return (mb >= 10 ? mb.toFixed(0) : mb.toFixed(1)) + " MB/s";
        }
        if (v >= 1024) return Math.round(v / 1024) + " KB/s";
        return Math.round(v) + " B/s";
    }

    function formatRateOrZero(bps) {
        const v = Number(bps || 0);
        if (v < 512) return "0";
        return formatRateShort(v);
    }

    function formatUptime(sec) {
        const s = Math.max(0, Math.floor(Number(sec || 0)));
        const d = Math.floor(s / 86400);
        const h = Math.floor((s % 86400) / 3600);
        const m = Math.floor((s % 3600) / 60);
        if (d > 0) return d + "d " + h + "h";
        if (h > 0) return h + "h " + m + "m";
        return m + "m";
    }

    function cpuColor(pct) {
        const v = Number(pct || 0);
        if (v >= 50) return "#f38ba8";
        if (v >= 20) return "#f9e2af";
        if (v >= 4) return "#89b4fa";
        return Theme.textSecondary;
    }

    function cpuHeatBg(pct) {
        const v = Number(pct || 0);
        if (v >= 50) return "#36f38ba8";
        if (v >= 20) return "#2cf9e2af";
        if (v >= 4) return "#1e89b4fa";
        return "transparent";
    }

    function ramHeatBg(kb) {
        const v = Number(kb || 0);
        if (v >= 2097152) return "#32f38ba8";
        if (v >= 1048576) return "#2af9e2af";
        if (v >= 262144) return "#1cffffff";
        return "transparent";
    }

    function diskHeatBg(bps) {
        const v = Number(bps || 0);
        if (v >= 10485760) return "#36f38ba8";
        if (v >= 1048576) return "#2cf9e2af";
        return "#16f9e2af";
    }

    function netHeatBg(bps) {
        const v = Number(bps || 0);
        if (v >= 5242880) return "#36f38ba8";
        if (v >= 524288) return "#2ca6e3a1";
        if (v >= 1024) return "#18a6e3a1";
        return "transparent";
    }

    function gpuColor(pct) {
        const v = Number(pct || 0);
        if (v >= 75) return "#f38ba8";
        if (v >= 35) return "#f9e2af";
        if (v >= 0.5) return "#f5c2e7";
        return Theme.textMuted;
    }

    function gpuHeatBg(pct) {
        const v = Number(pct || 0);
        if (v >= 75) return "#36f38ba8";
        if (v >= 35) return "#2cf9e2af";
        if (v >= 0.5) return "#24f5c2e7";
        return "transparent";
    }

    // -------- Persistent TaskMonitor bindings --------
    function sendSample() {
        TaskMonitor.requestFullSample(true);
    }

    Connections {
        target: TaskMonitor
        function onSampleUpdated() {
            if (!root.listMoving && root.subView === "processes") {
                root.syncUnifiedModel();
            }
        }
    }

    Timer {
        id: toplevelSyncTimer
        interval: 200
        repeat: false
        onTriggered: {
            if (root.subView === "processes") root.syncUnifiedModel();
        }
    }

    Timer {
        id: confirmResetTimer
        interval: 3500
        onTriggered: root.confirmKillKey = ""
    }

    Timer {
        id: extraStatusTimer
        interval: 2600
        onTriggered: root.extraStatusMsg = ""
    }

    Timer {
        id: postActionRefresh
        interval: 450
        onTriggered: {
            root.sendSample();
            if (root.subView === "services") root.fetchServices();
            else if (root.subView === "connections") root.fetchConnections();
            else if (root.subView === "startup") root.fetchStartup();
        }
    }

    // -------- Lazy On-Demand Extra Helper (Services / Connections / Startup) --------
    Process {
        id: extraProc
        running: false
        stdout: SplitParser {
            onRead: line => {
                const s = String(line || "").trim();
                if (!s) return;
                let obj = null;
                try { obj = JSON.parse(s); } catch (e) { return; }
                if (!obj || !obj.type) return;
                if (obj.type === "services") root.servicesItems = Array.isArray(obj.items) ? obj.items : [];
                else if (obj.type === "connections") root.connectionsItems = Array.isArray(obj.items) ? obj.items : [];
                else if (obj.type === "startup") root.startupItems = Array.isArray(obj.items) ? obj.items : [];
                else if (obj.type === "action") {
                    root.extraStatusMsg = obj.ok ? ("Done: " + obj.action + " " + obj.unit) : (obj.error || "Action failed");
                    extraStatusTimer.restart();
                    postActionRefresh.restart();
                }
            }
        }
    }

    function runExtra(args) {
        if (extraProc.running) extraProc.running = false;
        extraProc.command = ["python3", root.extraScript].concat(args);
        extraProc.running = true;
    }

    function fetchServices() { runExtra(["services", root.serviceScope]); }
    function fetchConnections() { runExtra(["connections"]); }
    function fetchStartup() { runExtra(["startup"]); }
    function runServiceAction(action, unit) { runExtra(["service-action", action, unit]); }

    onSubViewChanged: {
        root.confirmKillKey = "";
        if (subView === "services") root.fetchServices();
        else if (subView === "connections") root.fetchConnections();
        else if (subView === "startup") root.fetchStartup();
        else if (subView === "processes") root.syncUnifiedModel();
    }

    onFilterTextChanged: if (subView === "processes") root.syncUnifiedModel()
    onSortByChanged: root.syncUnifiedModel()
    onSortAscChanged: root.syncUnifiedModel()
    onGroupAppsOpenChanged: root.syncUnifiedModel()
    onGroupBgOpenChanged: root.syncUnifiedModel()
    onExpandedAppPidsChanged: root.syncUnifiedModel()
    onWindowTrayEpochChanged: if (!root.paused && !root.listMoving) root.syncUnifiedModel()

    // -------- Model Builder (in-place diff keeps scroll position locked) --------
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

    function cmpRows(a, b) {
        const dir = root.sortAsc ? 1 : -1;
        if (root.sortBy === "name") {
            const na = (a.title || a.comm || "").toLowerCase();
            const nb = (b.title || b.comm || "").toLowerCase();
            return na.localeCompare(nb) * dir;
        }
        if (root.sortBy === "ram") return (a.rssKb - b.rssKb) * dir;
        if (root.sortBy === "disk") return (a.diskBps - b.diskBps) * dir;
        if (root.sortBy === "net") return (a.netBps - b.netBps) * dir;
        if (root.sortBy === "gpu") {
            const gd = a.gpu - b.gpu;
            if (Math.abs(gd) > 0.05) return gd * dir;
            return (a.vramKb - b.vramKb) * dir;
        }
        const cd = a.cpu - b.cpu;
        if (Math.abs(cd) > 0.05) return cd * dir;
        return (a.rssKb - b.rssKb) * dir;
    }

    function syncUnifiedModel() {
        const q = root.filterText.trim().toLowerCase();
        const tree = root.pidTreeStats || ({});
        const ownedPids = ({});
        const apps = [];
        const nextPayloads = ({});
        const nextTreePids = ({});

        let appCpu = 0, appRam = 0, appDisk = 0, appNet = 0, appGpu = 0;

        // 1. Hyprland Windows (aggregated process trees, filtering unmapped/Wine helper windows)
        const wins = Hyprland.toplevels.values;
        for (let i = 0; i < wins.length; i++) {
            const tl = wins[i];
            if (!tl) continue;
            const ipc = tl.lastIpcObject || ({});
            const cls = ipc.class ? String(ipc.class) : "";
            const title = String(tl.title || ipc.title || cls || "");
            if (!title) continue;
            const wsId = tl.workspace ? tl.workspace.id : 0;
            const pid = ipc.pid ? parseInt(ipc.pid, 10) : 0;
            const ts = (pid > 0 && tree[String(pid)]) ? tree[String(pid)] : null;
            // Skip unmapped/hidden helper windows (e.g. Wine/XWayland "Default IME", "BaseWnd...", etc.)
            // that have no workspace and no tracked process tree, or unclassed helpers with no stats.
            if (wsId <= 0 && !ts) continue;
            if (!cls && !ts) continue;
            if (pid > 0 && ownedPids[String(pid)] && !ts && !cls) continue;
            const desk = cls ? DesktopEntries.heuristicLookup(cls) : null;
            const iconSrc = (desk && desk.icon) ? Quickshell.iconPath(desk.icon, true) : "";
            const winAddr = ipc.address ? String(ipc.address) : "";
            const pids = (ts && Array.isArray(ts.pids)) ? ts.pids : (pid > 0 ? [pid] : []);
            for (let p = 0; p < pids.length; p++) ownedPids[String(pids[p])] = true;
            const kids = (ts && Array.isArray(ts.children)) ? ts.children : [];
            const badge = wsId > 0 ? ("WS " + wsId) : "";
            if (q) {
                const hay = (title + " " + cls + " " + badge + " " + String(pid)).toLowerCase();
                let kidHit = false;
                for (let c = 0; c < kids.length; c++) {
                    if (String(kids[c].comm || "").toLowerCase().indexOf(q) !== -1) { kidHit = true; break; }
                }
                if (hay.indexOf(q) === -1 && !kidHit) continue;
            }
            const rk = "win:" + (winAddr || (String(pid) + ":" + i));
            nextPayloads[rk] = tl;
            nextTreePids[rk] = pids;
            const diskB = ts ? (numOr(ts.diskReadBps, 0) + numOr(ts.diskWriteBps, 0)) : 0;
            const netRxB = ts ? numOr(ts.netRxBps, 0) : 0;
            const netTxB = ts ? numOr(ts.netTxBps, 0) : 0;
            const netB = netRxB + netTxB;
            const cPct = ts ? numOr(ts.cpu, 0) : -1;
            const rKb = ts ? numOr(ts.rssKb, 0) : 0;
            const gPct = ts ? numOr(ts.gpu, 0) : -1;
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
                    iconSrc: iconSrc,
                    badge: badge,
                    winAddr: winAddr,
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

        // 2. Tray apps (resolve real PIDs from root.processes so tray apps support Kill / Suspend / Priority)
        const trays = SystemTray.items.values;
        const trayRows = [];
        const srcProcs = root.processes || [];
        for (let j = 0; j < trays.length; j++) {
            const it = trays[j];
            if (!it) continue;
            const rawId = String(it.id || "");
            const label = String(it.tooltipTitle || it.title || rawId || "Tray App");
            if (q && (label + " tray " + rawId).toLowerCase().indexOf(q) === -1) continue;
            const rk = "tray:" + rawId + ":" + j;
            nextPayloads[rk] = it;

            // Match tray ID / title against running processes (e.g. "steam" -> steam + steamwebhelper)
            const idKey = rawId.toLowerCase().replace(/\s+/g, "");
            const titleKey = label.toLowerCase().replace(/\s+/g, "");
            let mainPid = 0;
            let mainState = "S";
            const matchedPids = [];
            if (idKey.length >= 2) {
                for (let p = 0; p < srcProcs.length; p++) {
                    const pr = srcProcs[p];
                    if (!pr || !pr.pid) continue;
                    const cm = String(pr.comm || "").toLowerCase();
                    const exact = (cm === idKey || cm === titleKey);
                    const related = (!exact && idKey.length >= 4 && cm.indexOf(idKey) === 0);
                    if (exact || related) {
                        matchedPids.push(pr.pid);
                        if (exact && mainPid === 0) {
                            mainPid = pr.pid;
                            mainState = pr.state || "S";
                        }
                    }
                }
                if (mainPid === 0 && matchedPids.length > 0) mainPid = matchedPids[0];
            }

            nextTreePids[rk] = matchedPids;
            trayRows.push({
                row: makeRow({
                    rowKey: rk,
                    rowKind: "app",
                    isTray: true,
                    pid: mainPid,
                    state: mainState,
                    title: label,
                    subtitle: rawId || "System Tray",
                    iconSrc: it.icon || "",
                    badge: "Tray",
                    cpu: -1,
                    gpu: -1
                }),
                children: []
            });
        }

        apps.sort((a, b) => cmpRows(a.row, b.row));
        const allApps = apps.concat(trayRows);

        // 3. Background processes (zero double-counting)
        const bg = [];
        let bgCpu = 0, bgRam = 0, bgDisk = 0, bgNet = 0, bgGpu = 0;
        const src = root.processes || [];
        for (let i = 0; i < src.length; i++) {
            const pr = src[i];
            if (!pr) continue;
            if (!q && ownedPids[String(pr.pid)]) continue;
            if (q && String(pr.comm || "").toLowerCase().indexOf(q) === -1 && String(pr.pid || "").indexOf(q) === -1) continue;
            const diskB = numOr(pr.diskReadBps, 0) + numOr(pr.diskWriteBps, 0);
            const netRxB = numOr(pr.netRxBps, 0);
            const netTxB = numOr(pr.netTxBps, 0);
            const netB = netRxB + netTxB;
            bgCpu += numOr(pr.cpu, 0);
            bgRam += numOr(pr.rssKb, 0);
            bgDisk += diskB;
            bgNet += netB;
            bgGpu += numOr(pr.gpu, 0);
            bg.push(makeRow({
                rowKey: "proc:" + String(pr.pid),
                rowKind: "proc",
                pid: pr.pid,
                state: pr.state || "S",
                comm: pr.comm || "process",
                cpu: numOr(pr.cpu, 0),
                rssKb: numOr(pr.rssKb, 0),
                diskBps: diskB,
                netBps: netB,
                netRxBps: netRxB,
                netTxBps: netTxB,
                gpu: numOr(pr.gpu, 0),
                vramKb: numOr(pr.vramKb, 0)
            }));
        }
        bg.sort((a, b) => cmpRows(a, b));
        const trimmedBg = bg.slice(0, 75);

        const rows = [];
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
            if (root.groupAppsOpen) {
                for (let i = 0; i < allApps.length; i++) {
                    const entry = allApps[i];
                    const a = entry.row;
                    rows.push(a);
                    if (!a.isTray && a.pid > 0 && root.expandedAppPids[String(a.pid)] && entry.children.length > 0) {
                        for (let c = 0; c < entry.children.length; c++) {
                            const ch = entry.children[c];
                            rows.push(makeRow({
                                rowKey: "child:" + String(a.pid) + ":" + String(ch.pid),
                                rowKind: "child",
                                pid: ch.pid,
                                state: ch.state || "S",
                                comm: ch.comm || "process",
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
                sectionCount: bg.length,
                cpu: Math.min(100, bgCpu),
                rssKb: bgRam,
                diskBps: bgDisk,
                netBps: bgNet,
                gpu: Math.min(100, bgGpu)
            }));
            if (root.groupBgOpen) {
                for (let i = 0; i < trimmedBg.length; i++) rows.push(trimmedBg[i]);
            }
        }

        // Refresh live stats for currently selected row
        if (root.selectedRowKey.length > 0) {
            for (let i = 0; i < rows.length; i++) {
                if (rows[i].rowKey === root.selectedRowKey) {
                    root.selectedRowInfo = {
                        kind: rows[i].rowKind,
                        pid: rows[i].pid,
                        name: rows[i].rowKind === "app" ? rows[i].title : rows[i].comm,
                        badge: rows[i].badge,
                        winAddr: rows[i].winAddr,
                        isTray: rows[i].isTray,
                        state: rows[i].state,
                        cpu: rows[i].cpu,
                        rssKb: rows[i].rssKb,
                        diskBps: rows[i].diskBps,
                        netBps: rows[i].netBps,
                        netRxBps: rows[i].netRxBps,
                        netTxBps: rows[i].netTxBps,
                        gpu: rows[i].gpu,
                        vramKb: rows[i].vramKb
                    };
                    break;
                }
            }
        }

        root.appPayloads = nextPayloads;
        root.appTreePids = nextTreePids;

        for (let i = 0; i < rows.length; i++) {
            if (i < unifiedModel.count) {
                if (!sameRow(unifiedModel.get(i), rows[i])) {
                    unifiedModel.set(i, rows[i]);
                }
            } else {
                unifiedModel.append(rows[i]);
            }
        }
        if (unifiedModel.count > rows.length) {
            unifiedModel.remove(rows.length, unifiedModel.count - rows.length);
        }
    }

    // -------- Actions --------
    function toggleSort(key) {
        if (root.sortBy === key) {
            root.sortAsc = !root.sortAsc;
        } else {
            root.sortBy = key;
            root.sortAsc = (key === "name");
        }
    }

    function toggleExpandApp(pid) {
        const k = String(pid);
        const copy = Object.assign({}, root.expandedAppPids);
        copy[k] = !copy[k];
        root.expandedAppPids = copy;
    }

    function toggleGroupSection(which) {
        if (which === "apps") root.groupAppsOpen = !root.groupAppsOpen;
        else root.groupBgOpen = !root.groupBgOpen;
    }

    function toggleAllGroups() {
        const openAll = !(root.groupAppsOpen && root.groupBgOpen);
        root.groupAppsOpen = openAll;
        root.groupBgOpen = openAll;
    }

    function selectRow(rowKey, kind, pid, name, badge, winAddr, isTray, state, cpu, rssKb, diskBps, netBps, netRxBps, netTxBps, gpu, vramKb) {
        if (root.selectedRowKey === rowKey) {
            clearSelection();
            return;
        }
        root.selectedRowKey = rowKey;
        root.selectedRowInfo = {
            kind: kind, pid: pid, name: name, badge: badge, winAddr: winAddr,
            isTray: isTray, state: state, cpu: cpu, rssKb: rssKb, diskBps: diskBps,
            netBps: netBps, netRxBps: netRxBps, netTxBps: netTxBps, gpu: gpu, vramKb: vramKb
        };
        root.inspectorOpen = true;
        TaskMonitor.inspectPid((!isTray && pid > 0) ? pid : 0);
    }

    function clearSelection() {
        root.selectedRowKey = "";
        root.selectedRowInfo = ({});
        root.confirmKillKey = "";
        TaskMonitor.inspectPid(0);
    }

    function focusSelectedWindow(rowKey) {
        const tl = root.appPayloads[rowKey];
        if (!tl) return;
        SearchService.focusWindow(tl);
        IslandState.close();
    }

    function activateTrayRow(rowKey) {
        const it = root.appPayloads[rowKey];
        if (it && typeof it.activate === "function") it.activate();
    }

    function toggleSuspendPid(pid, isCurrentlyStopped) {
        const p = parseInt(pid, 10);
        if (isNaN(p) || p <= 1) return;
        Quickshell.execDetached(["kill", isCurrentlyStopped ? "-CONT" : "-STOP", String(p)]);
        postActionRefresh.restart();
    }

    function requestKill(key, pid, sig) {
        const p = parseInt(pid, 10);
        if (isNaN(p) || p <= 1) return;
        if (root.confirmKillKey !== key) {
            root.confirmKillKey = key;
            confirmResetTimer.restart();
            return;
        }
        root.confirmKillKey = "";
        Quickshell.execDetached(["kill", sig === "KILL" ? "-KILL" : "-TERM", String(p)]);
        postActionRefresh.restart();
    }

    function requestKillTree(key, pids) {
        if (!Array.isArray(pids) || pids.length === 0) return;
        if (root.confirmKillKey !== key) {
            root.confirmKillKey = key;
            confirmResetTimer.restart();
            return;
        }
        root.confirmKillKey = "";
        const args = ["kill", "-KILL"];
        for (let i = 0; i < pids.length; i++) {
            const p = parseInt(pids[i], 10);
            if (!isNaN(p) && p > 1) args.push(String(p));
        }
        if (args.length > 2) Quickshell.execDetached(args);
        postActionRefresh.restart();
    }

    function endTaskImmediate(pid, sig) {
        const p = parseInt(pid, 10);
        if (isNaN(p) || p <= 1) return;
        Quickshell.execDetached(["kill", sig === "KILL" ? "-KILL" : "-TERM", String(p)]);
        postActionRefresh.restart();
    }

    function endTreeImmediate(pids) {
        if (!Array.isArray(pids) || pids.length === 0) return;
        const args = ["kill", "-KILL"];
        for (let i = 0; i < pids.length; i++) {
            const p = parseInt(pids[i], 10);
            if (!isNaN(p) && p > 1) args.push(String(p));
        }
        if (args.length > 2) Quickshell.execDetached(args);
        postActionRefresh.restart();
    }

    function setProcessNice(pid, niceVal) {
        const p = parseInt(pid, 10);
        const n = parseInt(niceVal, 10);
        if (isNaN(p) || p <= 1 || isNaN(n)) return;
        Quickshell.execDetached(["renice", "-n", String(n), "-p", String(p)]);
        postActionRefresh.restart();
    }

    function setEfficiencyMode(pid) {
        const p = parseInt(pid, 10);
        if (isNaN(p) || p <= 1) return;
        Quickshell.execDetached(["renice", "-n", "19", "-p", String(p)]);
        Quickshell.execDetached(["ionice", "-c", "3", "-p", String(p)]);
        postActionRefresh.restart();
    }

    function cycleSampleRate() {
        TaskMonitor.cycleSampleRate();
    }

    // -------- NovaIsland keyboard interface --------
    function stepSubTab(delta) {
        const order = ["processes", "performance", "services", "connections", "startup"];
        let idx = order.indexOf(root.subView);
        if (idx < 0) idx = 0;
        root.subView = order[(idx + delta + order.length) % order.length];
    }

    function focusContent(ch) {
        if (ch && ch.length > 0) filterInput.text += ch;
        filterInput.cursorPosition = filterInput.text.length;
        filterInput.forceActiveFocus();
    }

    function handleEscape() {
        if (filterInput.text.length > 0) {
            filterInput.text = "";
            root.filterText = "";
            return true;
        }
        if (root.selectedRowKey.length > 0) {
            root.clearSelection();
            return true;
        }
        return false;
    }

    Component.onCompleted: {
        Hyprland.refreshToplevels();
        TaskMonitor.ensureRunning();
        root.syncUnifiedModel();
        toplevelSyncTimer.restart();
    }

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "apps") {
                root.confirmKillKey = "";
                Hyprland.refreshToplevels();
                TaskMonitor.ensureRunning();
                root.syncUnifiedModel();
                toplevelSyncTimer.restart();
            }
        }
    }

    // ======================== LAYOUT ========================
    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        anchors.topMargin: 8
        anchors.bottomMargin: 6
        spacing: 8

        // 1. Top Bar: 5 Sub-Tabs + Inline Search + Toolbar
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.minimumHeight: 32
            Layout.preferredHeight: 32
            Layout.maximumHeight: 32
            spacing: 6

            Repeater {
                model: [
                    { id: "processes",   label: "Processes" },
                    { id: "performance", label: "Performance" },
                    { id: "services",    label: "Services" },
                    { id: "connections", label: "Connections" },
                    { id: "startup",     label: "Startup" }
                ]

                delegate: Rectangle {
                    id: tPill
                    required property var modelData
                    readonly property bool active: root.subView === modelData.id
                    readonly property bool navFocused: tPill.active && IslandState.navZone === "sub"

                    implicitWidth: tTxt.implicitWidth + 16
                    implicitHeight: 26
                    radius: 7
                    color: tPill.navFocused
                        ? "#32ffffff"
                        : (tPill.active ? Theme.islandPill : (tMouse.containsMouse ? Theme.glassPillHover : "transparent"))
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Rectangle {
                        visible: tPill.navFocused
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 2
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 14; height: 2; radius: 1; color: Theme.accent
                    }

                    Text {
                        id: tTxt
                        anchors.centerIn: parent
                        text: modelData.label
                        color: tPill.active ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: tPill.active ? Font.DemiBold : Font.Medium
                    }

                    MouseArea {
                        id: tMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.subView = modelData.id;
                            IslandState.navZone = "sub";
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Inline Search Pill
            Rectangle {
                visible: root.subView !== "performance"
                Layout.preferredWidth: 230
                Layout.preferredHeight: 26
                radius: 8
                color: Theme.surfaceCard
                border.width: 1
                border.color: filterInput.activeFocus ? "#5589b4fa" : "#18ffffff"

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 6

                    Text {
                        text: ""
                        color: filterInput.text.length > 0 ? Theme.accent : Theme.textMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        TextInput {
                            id: filterInput
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.right: parent.right
                            color: Theme.textPrimary
                            selectionColor: "#5589b4fa"
                            selectedTextColor: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            clip: true
                            onTextChanged: root.filterText = text
                            onActiveFocusChanged: if (activeFocus) IslandState.navZone = "content"
                        }
                        Text {
                            visible: filterInput.text.length === 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.subView === "processes"
                                ? "Search name or PID…"
                                : (root.subView === "services"
                                    ? "Filter services…"
                                    : (root.subView === "connections" ? "Filter port or proc…" : "Filter startup…"))
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                        }
                    }

                    Text {
                        visible: filterInput.text.length > 0
                        text: "×"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -4
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { filterInput.text = ""; root.filterText = ""; }
                        }
                    }
                }
            }

            // Expand/Collapse Groups toggle
            Rectangle {
                visible: root.subView === "processes"
                width: 28; height: 26; radius: 7
                color: grpMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard
                Text {
                    anchors.centerIn: parent
                    text: (root.groupAppsOpen && root.groupBgOpen) ? "󰘕" : "󰘖"
                    color: Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }
                MouseArea {
                    id: grpMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleAllGroups()
                }
            }

            // Inspector Pane toggle
            Rectangle {
                visible: root.subView === "processes"
                width: 28; height: 26; radius: 7
                color: root.inspectorOpen ? "#2a89b4fa" : (insMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard)
                border.width: root.inspectorOpen ? 1 : 0
                border.color: "#4489b4fa"
                Text {
                    anchors.centerIn: parent
                    text: "󰡎"
                    color: root.inspectorOpen ? "#89b4fa" : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }
                MouseArea {
                    id: insMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: root.inspectorOpen = !root.inspectorOpen
                }
            }
        }

        // 2. Main View Area
        ColumnLayout {
            visible: root.subView === "processes"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 8

            TaskSparkStrip {
                tm: root
                onMetricClicked: metricId => {
                    perfView.activeMetric = metricId;
                    root.subView = "performance";
                }
            }

            TaskProcessesView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                tm: root
                unifiedModel: unifiedModel
            }
        }

        TaskPerformanceView {
            id: perfView
            visible: root.subView === "performance"
            Layout.fillWidth: true
            Layout.fillHeight: true
            tm: root
        }

        TaskExtraViews {
            visible: root.subView === "services" || root.subView === "connections" || root.subView === "startup"
            Layout.fillWidth: true
            Layout.fillHeight: true
            tm: root
            mode: root.subView
        }

        // 3. Argus-style Bottom Status Bar
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.minimumHeight: 26
            Layout.preferredHeight: 26
            Layout.maximumHeight: 26
            radius: 8
            color: "#10ffffff"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 12

                Text {
                    text: "Threads " + root.threadsTotal
                        + "  ·  Processes " + root.procsTotal
                        + "  ·  Cached " + root.cachedGb.toFixed(1) + " GB"
                        + "  ·  Up " + root.formatUptime(root.uptimeSec)
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }

                Item { Layout.fillWidth: true }

                // Refresh interval cycler
                Rectangle {
                    implicitWidth: rateTxt.implicitWidth + 12
                    implicitHeight: 18
                    radius: 5
                    color: rateMouse.containsMouse ? "#20ffffff" : "transparent"
                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 4
                        Rectangle { width: 5; height: 5; radius: 2.5; color: root.paused ? "#f9e2af" : "#89b4fa" }
                        Text {
                            id: rateTxt
                            text: root.paused ? "Paused" : ("Updates every " + (root.sampleIntervalMs % 1000 === 0 ? (root.sampleIntervalMs / 1000.0).toFixed(0) : (root.sampleIntervalMs / 1000.0).toFixed(1)) + "s")
                            color: root.paused ? "#f9e2af" : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                        }
                    }
                    MouseArea {
                        id: rateMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: root.cycleSampleRate()
                    }
                }

                // Pause/Resume button
                Rectangle {
                    width: 22; height: 18; radius: 5
                    color: pauseMouse.containsMouse ? "#24ffffff" : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: root.paused ? "▶" : "⏸"
                        color: root.paused ? "#a6e3a1" : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }
                    MouseArea {
                        id: pauseMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.paused = !root.paused;
                            if (!root.paused) root.sendSample();
                        }
                    }
                }

                Text {
                    text: "nova-sysmon"
                    color: Theme.textDim
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                }
            }
        }
    }
}
