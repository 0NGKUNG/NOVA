pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "../config"
import "../modules/island/tasks/MonitorHistory.js" as History
import "."

// Ultra-light Monitor telemetry singleton backed by native C nova-sysmon:
// - When Monitor tab is closed: sends QUICK every 3s (< 0.5ms) so 60-point graphs are always filled on open,
//   and triggers a smart SAMPLE snapshot on spikes (or periodically) for time-travel culprit inspection.
// - When Monitor tab is open: sends SAMPLE (alternating SAMPLE_NOGPU on 0.5s mode for low overhead).
// - When fullscreen is active: cleanly stops nova-sysmon (0% CPU / 0 KB RAM during games).
// - Hosts lazy extra helpers (Services / Connections / Startup) with dedicated fetch & action processes.
Singleton {
    id: root

    readonly property string sysmonBin: Config.scriptPath("nova-sysmon")
    readonly property string extraScript: Config.scriptPath("nova-sysmon-extra.py")
    readonly property bool activeOpen: IslandState.open && IslandState.activeTab === "apps"

    // Controls
    property bool paused: false
    property bool listMoving: false
    property int sampleIntervalMs: 1000 // 500 | 1000 | 1500 | 2000 | 5000
    property int inspectedPid: 0
    property int _fastTickCount: 0

    // Telemetry state
    property var staticInfo: ({})
    property real cpuPct: 0
    property real cpuGhz: 0
    property int tempC: 0
    property int nvmeTempC: 0
    property var corePcts: []

    property real ramUsedGb: 0
    property real ramTotalGb: 0
    property real ramPct: 0
    property real cachedGb: 0
    property real swapUsedGb: 0
    property real swapTotalGb: 0

    property real diskReadBps: 0
    property real diskWriteBps: 0
    property real diskActivePct: 0

    property real netRxBps: 0
    property real netTxBps: 0
    property int wifiSignalPct: 0

    property real gpuPct: 0
    property int gpuCurMhz: 0
    property int gpuMaxMhz: 0
    property real gpuVramKb: 0
    property string gpuDriver: ""
    property var gpuEngines: ({ render: 0, video: 0, copy: 0, compute: 0 })
    property var nvmeSmart: ({})
    property double _lastSmartFetchMs: 0
    property var procDetails: ({})
    property var procAnomalies: ({})
    property var _anomalyState: ({})
    property double _lastDaemonIngestMs: 0
    property bool _hydratedFromDaemon: false

    property int batPct: -1
    property real batWatts: 0
    property string batStatus: ""
    property real uptimeSec: 0
    property int threadsTotal: 0
    property int procsTotal: 0

    property var processes: []
    property var pidTreeStats: ({})
    property var topGpuProcs: []
    property var inspectData: ({})

    // Rolling 60-sample ring buffers (kept warm even when Monitor tab is closed)
    property var cpuHist: []
    property var ramHist: []
    property var gpuHist: []
    property var diskHist: []
    property var diskReadHist: []
    property var diskWriteHist: []
    property var netHist: []
    property var netRxHist: []
    property var netTxHist: []
    property var historyMeta: []
    property int historyTick: 0

    // Background smart spike snapshot state
    property double _lastBgSnapMs: 0
    property bool _pendingBgSnap: false
    property int _bgTickCount: 0

    // Lazy extra views state (0 cost until visited)
    property string serviceScope: "user"
    property string loadedServiceScope: ""
    property var servicesItems: []
    property var connectionsItems: []
    property var startupItems: []
    property string extraStatusMsg: ""

    signal sampleUpdated()
    signal extraActionCompleted(bool ok, string action, string unit)

    function numOr(v, fb) {
        const n = Number(v);
        return isFinite(n) ? n : fb;
    }

    function pushHist(arr, val) {
        const next = arr.slice(-(History.HISTORY_MAX - 1));
        next.push(val);
        return next;
    }

    function rootWindowPidsArg() {
        const wins = Hyprland.toplevels.values;
        const pids = [];
        const seen = ({});
        for (let i = 0; i < wins.length; i++) {
            const tl = wins[i];
            if (!tl || !tl.lastIpcObject || !tl.lastIpcObject.pid) continue;
            const p = parseInt(tl.lastIpcObject.pid, 10);
            if (!isNaN(p) && p > 1 && !seen[String(p)]) {
                seen[String(p)] = true;
                pids.push(String(p));
            }
        }
        return pids.join(",");
    }

    function ensureRunning() {
        if (!DesktopService.fullscreenActive && !sysmonProc.running) {
            sysmonProc.running = true;
        }
    }

    property bool _procReady: false

    function sendQuick() {
        if (!sysmonProc.running || !root._procReady || DesktopService.fullscreenActive) return;
        sysmonProc.write("QUICK\n");
    }

    function requestFullSample(forceGpu) {
        if (DesktopService.fullscreenActive) return;
        if (!sysmonProc.running) {
            sysmonProc.running = true;
            return;
        }
        if (!root._procReady) return;
        const useNoGpu = !forceGpu && root.sampleIntervalMs <= 500 && (root._fastTickCount % 2 === 1);
        root._fastTickCount += 1;
        const roots = rootWindowPidsArg();
        const cmd = useNoGpu ? "SAMPLE_NOGPU" : "SAMPLE";
        sysmonProc.write(roots.length > 0 ? (cmd + " " + roots + "\n") : (cmd + "\n"));
    }

    function inspectPid(pid) {
        const p = parseInt(pid, 10) || 0;
        root.inspectedPid = p;
        root.inspectData = ({});
    }

    // -------- Lazy On-Demand Extra Helpers (dedicated fetch & action processes) --------
    Timer {
        id: extraStatusTimer
        interval: 2600
        onTriggered: root.extraStatusMsg = ""
    }

    function _handleExtraJson(line) {
        const s = String(line || "").trim();
        if (!s) return;
        let obj = null;
        try { obj = JSON.parse(s); } catch (e) { return; }
        if (!obj || !obj.type) return;
        if (obj.type === "services") {
            root.loadedServiceScope = String(obj.scope || root.serviceScope || "user");
            root.servicesItems = Array.isArray(obj.items) ? obj.items : [];
        } else if (obj.type === "connections") {
            root.connectionsItems = Array.isArray(obj.items) ? obj.items : [];
        } else if (obj.type === "startup") {
            root.startupItems = Array.isArray(obj.items) ? obj.items : [];
        } else if (obj.type === "action") {
            const ok = !!obj.ok;
            const act = String(obj.action || "");
            const unit = String(obj.unit || "");
            root.extraStatusMsg = ok ? ("Done: " + act + " " + unit) : (obj.error || "Action failed");
            extraStatusTimer.restart();
            root.extraActionCompleted(ok, act, unit);
        } else if (obj.type === "affinity-action") {
            const ok = !!obj.ok;
            if (ok && Number(obj.pid || 0) === Number((root.procDetails && root.procDetails.pid) || 0)) {
                root.procDetails = Object.assign({}, root.procDetails, { affinity: obj.affinity || [] });
            }
            root.extraStatusMsg = ok
                ? ("Affinity applied (" + (obj.affinity ? obj.affinity.length : 0) + " cores)")
                : String(obj.error || "Affinity update failed");
            extraStatusTimer.restart();
        }
    }

    function _handleDetailsJson(line) {
        const s = String(line || "").trim();
        if (!s) return;
        let obj = null;
        try { obj = JSON.parse(s); } catch (e) { return; }
        if (!obj || !obj.type) return;
        if (obj.type === "proc-details") {
            root.procDetails = obj;
        } else if (obj.type === "nvme-smart") {
            root.nvmeSmart = obj;
        }
    }

    Process {
        id: detailsProc
        running: false
        stdout: SplitParser {
            onRead: line => root._handleDetailsJson(line)
        }
    }

    Process {
        id: extraFetchProc
        running: false
        stdout: SplitParser {
            onRead: line => root._handleExtraJson(line)
        }
    }

    Process {
        id: extraActionProc
        running: false
        stdout: SplitParser {
            onRead: line => root._handleExtraJson(line)
        }
    }

    function runExtraFetch(args) {
        if (extraFetchProc.running) extraFetchProc.running = false;
        extraFetchProc.command = ["python3", root.extraScript].concat(args);
        extraFetchProc.running = true;
    }

    function fetchServices() { root.runExtraFetch(["services", root.serviceScope]); }
    function fetchConnections() { root.runExtraFetch(["connections"]); }
    function fetchStartup() { root.runExtraFetch(["startup"]); }

    function fetchProcDetails(pid) {
        const p = parseInt(pid, 10) || 0;
        if (p <= 0) return;
        if (detailsProc.running) detailsProc.running = false;
        detailsProc.command = ["python3", root.extraScript, "proc-details", String(p)];
        detailsProc.running = true;
    }

    function fetchNvmeSmart(force) {
        const now = Date.now();
        if (!force && root.nvmeSmart && root.nvmeSmart.ok && (now - root._lastSmartFetchMs) < 300000) return;
        root._lastSmartFetchMs = now;
        if (detailsProc.running) detailsProc.running = false;
        detailsProc.command = ["python3", root.extraScript, "nvme-smart"];
        detailsProc.running = true;
    }

    function setProcessAffinity(pid, coresArr) {
        const p = parseInt(pid, 10) || 0;
        if (p <= 1 || !Array.isArray(coresArr) || coresArr.length === 0) return;
        if (extraActionProc.running) return;
        extraActionProc.command = ["python3", root.extraScript, "set-affinity", String(p), coresArr.join(",")];
        extraActionProc.running = true;
    }

    function hydrateFromDaemon() {
        if (root._hydratedFromDaemon || !DaemonClient.tokenReady) return;
        root._hydratedFromDaemon = true;
        DaemonClient.apiCall("GET", "/api/monitor/history?range=3m", null, res => {
            if (!res || !res.ok || !Array.isArray(res.samples)) return;
            if (res.samples.length <= root.historyMeta.length) return;
            const cpuH = [], ramH = [], gpuH = [], dH = [], drH = [], dwH = [], nH = [], rxH = [], txH = [], meta = [];
            for (let i = 0; i < res.samples.length; i++) {
                const s = res.samples[i];
                if (!s) continue;
                cpuH.push(numOr(s.cpu, 0));
                ramH.push(numOr(s.ram, 0));
                gpuH.push(numOr(s.gpu, 0));
                dH.push(numOr(s.diskMb, 0));
                drH.push(numOr(s.diskReadMb, 0));
                dwH.push(numOr(s.diskWriteMb, 0));
                nH.push(numOr(s.netKb, 0));
                rxH.push(numOr(s.netRxKb, 0));
                txH.push(numOr(s.netTxKb, 0));
                meta.push(s);
            }
            root.cpuHist = cpuH;
            root.ramHist = ramH;
            root.gpuHist = gpuH;
            root.diskHist = dH;
            root.diskReadHist = drH;
            root.diskWriteHist = dwH;
            root.netHist = nH;
            root.netRxHist = rxH;
            root.netTxHist = txH;
            root.historyMeta = meta;
            root.historyTick += 1;
        });
    }

    function ingestToDaemon(entry, force) {
        if (!entry || !DaemonClient.tokenReady) return;
        const now = Date.now();
        if (!force && (now - root._lastDaemonIngestMs) < 3000) return;
        root._lastDaemonIngestMs = now;
        DaemonClient.apiCall("POST", "/api/monitor/ingest", entry, null);
    }

    function fetchHistoryRange(range, cb) {
        const clean = (range === "15m" || range === "1h" || range === "24h") ? range : "3m";
        if (!DaemonClient.tokenReady) {
            if (cb) cb({ ok: false, range: clean, maxPts: 60, samples: [] });
            return;
        }
        DaemonClient.apiCall("GET", "/api/monitor/history?range=" + clean, null, res => {
            if (cb) cb(res || { ok: false, range: clean, maxPts: 60, samples: [] });
        });
    }

    function runServiceAction(action, unit, scope) {
        if (extraActionProc.running) return;
        const sc = scope ? String(scope) : root.serviceScope;
        extraActionProc.command = ["python3", root.extraScript, "service-action", String(action), String(unit), sc];
        extraActionProc.running = true;
    }

    function cycleSampleRate() {
        const rates = [500, 1000, 1500, 2000, 5000];
        const idx = rates.indexOf(root.sampleIntervalMs);
        root.sampleIntervalMs = rates[(idx + 1) % rates.length];
    }

    function applyScalarsAndPushHistory(obj, isQuick, procsForSnap) {
        root.cpuPct = numOr(obj.cpuPct, 0);
        root.cpuGhz = numOr(obj.cpuGhz, 0);
        root.tempC = Math.round(numOr(obj.tempC, 0));
        root.nvmeTempC = Math.round(numOr(obj.nvmeTempC, 0));
        if (Array.isArray(obj.corePcts)) root.corePcts = obj.corePcts;

        const rTot = numOr(obj.ramTotalKb, 0);
        const rUsed = numOr(obj.ramUsedKb, 0);
        root.ramTotalGb = rTot / 1048576.0;
        root.ramUsedGb = rUsed / 1048576.0;
        root.ramPct = rTot > 0 ? Math.min(100, (rUsed * 100.0) / rTot) : 0;
        root.cachedGb = (numOr(obj.cachedKb, 0) + numOr(obj.buffersKb, 0)) / 1048576.0;
        root.swapUsedGb = numOr(obj.swapUsedKb, 0) / 1048576.0;
        root.swapTotalGb = numOr(obj.swapTotalKb, 0) / 1048576.0;

        root.diskReadBps = numOr(obj.diskReadBps, 0);
        root.diskWriteBps = numOr(obj.diskWriteBps, 0);
        root.diskActivePct = numOr(obj.diskActivePct, 0);

        root.netRxBps = numOr(obj.netRxBps, 0);
        root.netTxBps = numOr(obj.netTxBps, 0);
        root.wifiSignalPct = Math.round(numOr(obj.wifiSignalPct, 0));

        if (obj.gpuPct !== undefined) root.gpuPct = numOr(obj.gpuPct, root.gpuPct);
        if (obj.gpuCurMhz !== undefined) root.gpuCurMhz = Math.round(numOr(obj.gpuCurMhz, root.gpuCurMhz));
        if (obj.gpuMaxMhz !== undefined) root.gpuMaxMhz = Math.round(numOr(obj.gpuMaxMhz, root.gpuMaxMhz));
        if (!isQuick && obj.gpuVramKb !== undefined) {
            root.gpuVramKb = numOr(obj.gpuVramKb, root.gpuVramKb);
        }

        root.batPct = Math.round(numOr(obj.batPct, -1));
        root.batWatts = numOr(obj.batWatts, 0);
        root.batStatus = String(obj.batStatus || "");
        root.uptimeSec = numOr(obj.uptimeSec, 0);

        root.cpuHist = pushHist(root.cpuHist, root.cpuPct);
        root.ramHist = pushHist(root.ramHist, root.ramPct);
        root.gpuHist = pushHist(root.gpuHist, root.gpuPct);
        const drMb = root.diskReadBps / 1048576.0;
        const dwMb = root.diskWriteBps / 1048576.0;
        root.diskHist = pushHist(root.diskHist, drMb + dwMb);
        root.diskReadHist = pushHist(root.diskReadHist, drMb);
        root.diskWriteHist = pushHist(root.diskWriteHist, dwMb);
        const rxKb = root.netRxBps / 1024.0;
        const txKb = root.netTxBps / 1024.0;
        root.netHist = pushHist(root.netHist, rxKb + txKb);
        root.netRxHist = pushHist(root.netRxHist, rxKb);
        root.netTxHist = pushHist(root.netTxHist, txKb);

        const tsMs = Date.now();
        const entry = {
            tsMs: tsMs,
            timeLabel: History.formatTimeLabel(tsMs),
            cpu: root.cpuPct,
            ram: root.ramPct,
            ramGb: root.ramUsedGb,
            diskMb: drMb + dwMb,
            diskReadMb: drMb,
            diskWriteMb: dwMb,
            netKb: rxKb + txKb,
            netRxKb: rxKb,
            netTxKb: txKb,
            gpu: root.gpuPct,
            gpuMhz: root.gpuCurMhz,
            hasTop: false,
            top: null
        };
        if (!isQuick && Array.isArray(procsForSnap) && procsForSnap.length > 0) {
            entry.top = History.extractTopConsumers(procsForSnap, 5);
            entry.hasTop = true;
        }
        root.historyMeta = pushHist(root.historyMeta, entry);
        root.historyTick += 1;
        root.ingestToDaemon(entry, entry.hasTop);

        if (isQuick && !root.activeOpen && sysmonProc.running && root._procReady && !DesktopService.fullscreenActive) {
            root._bgTickCount += 1;
            const spike = History.isSpikeSample(entry);
            const periodic = (root._bgTickCount % 6 === 1);
            const minGap = spike ? 6000 : 18000;
            if ((spike || periodic) && !root._pendingBgSnap && (tsMs - root._lastBgSnapMs >= minGap)) {
                root._pendingBgSnap = true;
                root._lastBgSnapMs = tsMs;
                sysmonProc.write("SAMPLE\n");
            }
        }
    }

    function handleLine(rawLine) {
        const s = String(rawLine || "").trim();
        if (!s) return;
        let obj = null;
        try { obj = JSON.parse(s); } catch (e) { return; }
        if (!obj || !obj.type) return;

        if (obj.type === "static") {
            root.staticInfo = obj;
            if (obj.gpuDriver) root.gpuDriver = String(obj.gpuDriver);
            return;
        }
        if (obj.type === "inspect") {
            if (obj.ok && Number(obj.pid || 0) === root.inspectedPid) {
                root.inspectData = obj;
            }
            return;
        }
        if (obj.type === "quick") {
            applyScalarsAndPushHistory(obj, true, null);
            return;
        }
        if (obj.type !== "sample") return;

        root.threadsTotal = Math.round(numOr(obj.threadsTotal, 0));
        root.procsTotal = Math.round(numOr(obj.procsTotal, 0));
        root.pidTreeStats = (obj.tree && typeof obj.tree === "object") ? obj.tree : ({});
        if (obj.gpuVramKb !== undefined) {
            root.gpuVramKb = numOr(obj.gpuVramKb, root.gpuVramKb);
        }
        if (obj.gpuEngines && typeof obj.gpuEngines === "object") {
            root.gpuEngines = {
                render: numOr(obj.gpuEngines.render, 0),
                video: numOr(obj.gpuEngines.video, 0),
                copy: numOr(obj.gpuEngines.copy, 0),
                compute: numOr(obj.gpuEngines.compute, 0)
            };
        }
        if (Array.isArray(obj.procs)) {
            root.processes = obj.procs;
            const gp = obj.procs.filter(p => p && (Number(p.gpu || 0) > 0 || Number(p.vramKb || 0) > 0));
            gp.sort((a, b) => (Number(b.gpu || 0) - Number(a.gpu || 0)) || (Number(b.vramKb || 0) - Number(a.vramKb || 0)));
            root.topGpuProcs = gp.slice(0, 5);
            const anom = History.updateAnomalyTracker(root._anomalyState, obj.procs, Date.now());
            root._anomalyState = anom.state;
            root.procAnomalies = anom.badges;
        }

        if (!root.activeOpen && root._pendingBgSnap) {
            root._pendingBgSnap = false;
            if (root.historyMeta.length > 0 && Array.isArray(root.processes) && root.processes.length > 0) {
                const copy = root.historyMeta.slice();
                const last = Object.assign({}, copy[copy.length - 1], {
                    top: History.extractTopConsumers(root.processes, 5),
                    hasTop: true
                });
                copy[copy.length - 1] = last;
                root.historyMeta = copy;
                root.historyTick += 1;
                root.ingestToDaemon(last, true);
            }
            return;
        }

        root._pendingBgSnap = false;
        applyScalarsAndPushHistory(obj, false, root.processes);
        root.sampleUpdated();
    }

    Process {
        id: sysmonProc
        running: false
        stdinEnabled: true
        command: [root.sysmonBin]

        onStarted: {
            root._procReady = true;
            root._pendingBgSnap = false;
            if (!root.staticInfo || !root.staticInfo.hostModel) {
                sysmonProc.write("STATIC\n");
            }
            if (root.activeOpen) {
                root.requestFullSample(true);
            } else {
                root.sendQuick();
            }
            warmupTimer.restart();
        }

        onExited: {
            root._procReady = false;
            root._pendingBgSnap = false;
        }

        stdout: SplitParser {
            onRead: line => root.handleLine(line)
        }
    }

    Timer {
        id: warmupTimer
        interval: 350
        repeat: false
        onTriggered: {
            if (DesktopService.fullscreenActive || !sysmonProc.running) return;
            if (root.activeOpen && !root.paused) root.requestFullSample(true);
            else if (!root.activeOpen) root.sendQuick();
        }
    }

    // Lightweight background QUICK ticker (3s) so 60-point sparklines are always filled on open
    Timer {
        id: backgroundTimer
        interval: 3000
        repeat: true
        running: !root.activeOpen && !DesktopService.fullscreenActive && sysmonProc.running
        onTriggered: root.sendQuick()
    }

    // Foreground full sampler while Monitor tab is open
    Timer {
        id: sampleTimer
        interval: root.sampleIntervalMs
        repeat: true
        running: root.activeOpen && !root.paused && !DesktopService.fullscreenActive && sysmonProc.running
        onTriggered: {
            if (!root.listMoving) root.requestFullSample(false);
        }
    }

    onActiveOpenChanged: {
        if (!root.activeOpen) {
            warmupTimer.stop();
            root.inspectedPid = 0;
            root.listMoving = false;
            return;
        }
        Hyprland.refreshToplevels();
        root.ensureRunning();
        root._fastTickCount = 0;
        root.requestFullSample(true);
        warmupTimer.restart();
    }

    Connections {
        target: DesktopService
        function onFullscreenActiveChanged() {
            if (DesktopService.fullscreenActive) {
                warmupTimer.stop();
                root._pendingBgSnap = false;
                if (sysmonProc.running) {
                    sysmonProc.write("QUIT\n");
                    sysmonProc.running = false;
                }
            } else {
                root.ensureRunning();
            }
        }
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root.hydrateFromDaemon();
        }
    }

    Component.onCompleted: {
        Hyprland.refreshToplevels();
        root.ensureRunning();
        if (DaemonClient.tokenReady) root.hydrateFromDaemon();
    }
}
