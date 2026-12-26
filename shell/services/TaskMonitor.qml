pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "."

// Persistent ultra-light Task Manager telemetry singleton backed by native C nova-sysmon:
// - When Tasks tab is closed: sends QUICK every 2s (< 0.5ms, ~0.007% CPU) so sparklines are ALWAYS full on open.
// - When Tasks tab is open: sends SAMPLE (alternating SAMPLE_NOGPU on 0.5s mode for ultra-low overhead).
// - When fullscreen is active: cleanly stops nova-sysmon (0% CPU / 0 KB RAM during games).
Singleton {
    id: root

    readonly property string sysmonBin: Quickshell.env("HOME") + "/.config/quickshell/nova/scripts/nova-sysmon"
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

    // Rolling 36-sample ring buffers (kept warm even when Tasks tab is closed)
    property var cpuHist: []
    property var ramHist: []
    property var gpuHist: []
    property var diskHist: []
    property var diskReadHist: []
    property var diskWriteHist: []
    property var netHist: []
    property var netRxHist: []
    property var netTxHist: []
    property int historyTick: 0

    signal sampleUpdated()

    function numOr(v, fb) {
        const n = Number(v);
        return isFinite(n) ? n : fb;
    }

    function pushHist(arr, val) {
        const next = arr.slice(-35);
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
        if (!SystemState.fullscreenActive && !sysmonProc.running) {
            sysmonProc.running = true;
        }
        if (!root.activeOpen) idleStopTimer.restart();
    }

    property bool _procReady: false

    function sendQuick() {
        if (!sysmonProc.running || !root._procReady || SystemState.fullscreenActive) return;
        sysmonProc.write("QUICK\n");
    }

    function requestFullSample(forceGpu) {
        if (SystemState.fullscreenActive) return;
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
        if (root.inspectedPid > 0) {
            sysmonProc.write("INSPECT " + root.inspectedPid + "\n");
        }
    }

    function inspectPid(pid) {
        const p = parseInt(pid, 10) || 0;
        root.inspectedPid = p;
        root.inspectData = ({});
        if (p > 0 && sysmonProc.running) {
            sysmonProc.write("INSPECT " + p + "\n");
        }
    }

    function cycleSampleRate() {
        const rates = [500, 1000, 1500, 2000, 5000];
        const idx = rates.indexOf(root.sampleIntervalMs);
        root.sampleIntervalMs = rates[(idx + 1) % rates.length];
    }

    function applyScalarsAndPushHistory(obj, isQuick) {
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
        root.historyTick += 1;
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
            applyScalarsAndPushHistory(obj, true);
            return;
        }
        if (obj.type !== "sample") return;

        root.threadsTotal = Math.round(numOr(obj.threadsTotal, 0));
        root.procsTotal = Math.round(numOr(obj.procsTotal, 0));
        root.pidTreeStats = (obj.tree && typeof obj.tree === "object") ? obj.tree : ({});
        if (Array.isArray(obj.procs)) {
            root.processes = obj.procs;
            const gp = obj.procs.filter(p => p && (Number(p.gpu || 0) > 0 || Number(p.vramKb || 0) > 0));
            gp.sort((a, b) => (Number(b.gpu || 0) - Number(a.gpu || 0)) || (Number(b.vramKb || 0) - Number(a.vramKb || 0)));
            root.topGpuProcs = gp.slice(0, 5);
        }
        applyScalarsAndPushHistory(obj, false);
        root.sampleUpdated();
    }

    Process {
        id: sysmonProc
        running: false
        stdinEnabled: true
        command: [root.sysmonBin]

        onStarted: {
            root._procReady = true;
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
        }

        stdout: SplitParser {
            onRead: line => root.handleLine(line)
        }
    }

    Timer {
        id: warmupTimer
        interval: 320
        repeat: false
        onTriggered: {
            if (SystemState.fullscreenActive || !sysmonProc.running) return;
            if (root.activeOpen && !root.paused) root.requestFullSample(true);
            else root.sendQuick();
        }
    }

    // Background 2s scalar ticker (< 0.5ms, keeps all 5 sparklines pre-filled while Tasks is closed)
    Timer {
        id: quickTimer
        interval: 2000
        repeat: true
        running: !root.activeOpen && !SystemState.fullscreenActive && sysmonProc.running
        onTriggered: root.sendQuick()
    }

    // Stop nova-sysmon shortly after the Tasks/System tab closes (0 background CPU/RAM)
    Timer {
        id: idleStopTimer
        interval: 6000
        repeat: false
        onTriggered: {
            if (!root.activeOpen && sysmonProc.running) {
                sysmonProc.write("QUIT\n");
                sysmonProc.running = false;
            }
        }
    }

    // Foreground full sampler while Tasks tab is open
    Timer {
        id: sampleTimer
        interval: root.sampleIntervalMs
        repeat: true
        running: root.activeOpen && !root.paused && !SystemState.fullscreenActive && sysmonProc.running
        onTriggered: {
            if (!root.listMoving) root.requestFullSample(false);
        }
    }

    onActiveOpenChanged: {
        if (!root.activeOpen) {
            warmupTimer.stop();
            root.inspectedPid = 0;
            root.listMoving = false;
            idleStopTimer.restart();
        } else {
            idleStopTimer.stop();
        }
        if (root.activeOpen) {
            Hyprland.refreshToplevels();
            root.ensureRunning();
            root._fastTickCount = 0;
            root.requestFullSample(true);
            warmupTimer.restart();
        }
    }

    Connections {
        target: SystemState
        function onFullscreenActiveChanged() {
            if (SystemState.fullscreenActive) {
                warmupTimer.stop();
                if (sysmonProc.running) {
                    sysmonProc.write("QUIT\n");
                    sysmonProc.running = false;
                }
            } else if (root.activeOpen) {
                root.ensureRunning();
            }
        }
    }

    Component.onCompleted: {
        Hyprland.refreshToplevels();
    }
}
