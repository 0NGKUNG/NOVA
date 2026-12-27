import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.SystemTray
import "../../config"
import "../../services"
import "./tasks"
import "./tasks/TaskModelBuilder.js" as ModelBuilder

// NOVA Task Manager v2 (Argus-inspired, NOVA Catppuccin Frosted Glass, native C nova-sysmon backend)
Item {
    id: root

    readonly property int preferredWidth: 1060
    readonly property int preferredHeight: 540
    property var panelWindow: null

    // View & UI state
    property string focusedMetric: ""    // "" | "cpu" | "memory" | "disk" | "network" | "gpu"
    property var _iconCache: ({})
    property string sortBy: "cpu"        // "cpu" | "ram" | "disk" | "gpu" | "name"
    property bool sortAsc: false
    property string filterText: ""
    property bool groupAppsOpen: true
    property bool groupBgOpen: true
    property bool expandedAppsReady: false
    property var expandedAppPids: ({})
    readonly property bool paused: TaskMonitor.paused
    readonly property bool listMoving: TaskMonitor.listMoving
    property int sampleIntervalMs: TaskMonitor.sampleIntervalMs
    property string confirmKillKey: ""

    function setListMoving(v) { TaskMonitor.listMoving = !!v; }
    function togglePaused() {
        TaskMonitor.paused = !TaskMonitor.paused;
        if (!TaskMonitor.paused) root.sendSample();
    }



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
    readonly property var gpuEngines: TaskMonitor.gpuEngines
    readonly property var nvmeSmart: TaskMonitor.nvmeSmart
    readonly property var procDetails: TaskMonitor.procDetails
    readonly property var procAnomalies: TaskMonitor.procAnomalies

    readonly property int batPct: TaskMonitor.batPct
    readonly property real batWatts: TaskMonitor.batWatts
    readonly property string batStatus: TaskMonitor.batStatus
    readonly property real uptimeSec: TaskMonitor.uptimeSec
    readonly property int threadsTotal: TaskMonitor.threadsTotal
    readonly property int procsTotal: TaskMonitor.procsTotal

    readonly property var processes: TaskMonitor.processes
    readonly property var pidTreeStats: TaskMonitor.pidTreeStats
    readonly property var topGpuProcs: TaskMonitor.topGpuProcs

    // Persistent 60-sample sparkline histories + parallel metadata
    readonly property var cpuHist: TaskMonitor.cpuHist
    readonly property var ramHist: TaskMonitor.ramHist
    readonly property var gpuHist: TaskMonitor.gpuHist
    readonly property var diskHist: TaskMonitor.diskHist
    readonly property var diskReadHist: TaskMonitor.diskReadHist
    readonly property var diskWriteHist: TaskMonitor.diskWriteHist
    readonly property var netHist: TaskMonitor.netHist
    readonly property var netRxHist: TaskMonitor.netRxHist
    readonly property var netTxHist: TaskMonitor.netTxHist
    readonly property var historyMeta: TaskMonitor.historyMeta
    readonly property int historyTick: TaskMonitor.historyTick

    readonly property int windowTrayEpoch: Hyprland.toplevels.values.length * 1000 + SystemTray.items.values.length

    ListModel { id: unifiedModel }

    // -------- Formatters & Heatmap helpers (delegated to TaskModelBuilder.js) --------
    function numOr(v, fb) { return ModelBuilder.numOr(v, fb); }
    function formatCpu(pct) { return ModelBuilder.formatCpu(pct); }
    function formatRam(kb) { return ModelBuilder.formatRam(kb); }
    function formatRateShort(bps) { return ModelBuilder.formatRateShort(bps); }
    function formatRateOrZero(bps) { return ModelBuilder.formatRateOrZero(bps); }
    function formatUptime(sec) { return ModelBuilder.formatUptime(sec); }

    function cpuColor(pct) {
        const v = Number(pct || 0);
        if (v >= 50) return Theme.red;
        if (v >= 20) return Theme.yellow;
        if (v >= 4) return Theme.accent;
        return Theme.textSecondary;
    }

    function cpuHeatBg(pct) {
        const v = Number(pct || 0);
        if (v >= 50) return Theme.alpha(Theme.red, 0.21);
        if (v >= 20) return Theme.alpha(Theme.yellow, 0.17);
        if (v >= 4) return Theme.alpha(Theme.accent, 0.12);
        return "transparent";
    }

    function ramHeatBg(kb) {
        const v = Number(kb || 0);
        if (v >= 2097152) return Theme.alpha(Theme.red, 0.20);
        if (v >= 1048576) return Theme.alpha(Theme.yellow, 0.16);
        if (v >= 262144) return Theme.glassPillHover;
        return "transparent";
    }

    function diskHeatBg(bps) {
        const v = Number(bps || 0);
        if (v >= 10485760) return Theme.alpha(Theme.red, 0.21);
        if (v >= 1048576) return Theme.alpha(Theme.yellow, 0.17);
        return Theme.alpha(Theme.yellow, 0.09);
    }

    function netHeatBg(bps) {
        const v = Number(bps || 0);
        if (v >= 5242880) return Theme.alpha(Theme.red, 0.21);
        if (v >= 524288) return Theme.alpha(Theme.green, 0.17);
        if (v >= 1024) return Theme.alpha(Theme.green, 0.09);
        return "transparent";
    }

    function gpuColor(pct) {
        const v = Number(pct || 0);
        if (v >= 75) return Theme.red;
        if (v >= 35) return Theme.yellow;
        if (v >= 0.5) return Theme.pink;
        return Theme.textMuted;
    }

    function gpuHeatBg(pct) {
        const v = Number(pct || 0);
        if (v >= 75) return Theme.alpha(Theme.red, 0.21);
        if (v >= 35) return Theme.alpha(Theme.yellow, 0.17);
        if (v >= 0.5) return Theme.alpha(Theme.pink, 0.14);
        return "transparent";
    }

    // -------- Persistent TaskMonitor bindings --------
    function sendSample() {
        TaskMonitor.requestFullSample(true);
    }

    Connections {
        target: TaskMonitor
        function onSampleUpdated() {
            if (!root.listMoving && root.focusedMetric === "") {
                root.syncUnifiedModel();
            }
        }
    }

    Timer {
        id: toplevelSyncTimer
        interval: 200
        repeat: false
        onTriggered: {
            if (root.focusedMetric === "") root.syncUnifiedModel();
        }
    }

    Timer {
        id: confirmResetTimer
        interval: 3500
        onTriggered: root.confirmKillKey = ""
    }

    Timer {
        id: postActionRefresh
        interval: 450
        onTriggered: root.sendSample()
    }

    onFocusedMetricChanged: {
        root.confirmKillKey = "";
        if (root.focusedMetric === "") {
            root.syncUnifiedModel();
        }
    }

    onFilterTextChanged: if (root.focusedMetric === "") root.syncUnifiedModel()
    onSortByChanged: root.syncUnifiedModel()
    onSortAscChanged: root.syncUnifiedModel()
    onGroupAppsOpenChanged: root.syncUnifiedModel()
    onGroupBgOpenChanged: root.syncUnifiedModel()
    onExpandedAppPidsChanged: root.syncUnifiedModel()
    onWindowTrayEpochChanged: if (!root.paused && !root.listMoving) root.syncUnifiedModel()

    // -------- Model Builder (delegated to pure-JS TaskModelBuilder.js) --------
    function syncUnifiedModel() {
        const nextPayloads = ({});
        const winDescriptors = [];
        const wins = Hyprland.toplevels.values;
        for (let i = 0; i < wins.length; i++) {
            const tl = wins[i];
            if (!tl) continue;
            const ipc = tl.lastIpcObject || ({});
            const cls = ipc.class ? String(ipc.class) : "";
            const title = String(tl.title || ipc.title || cls || "");
            if (!title) continue;
            const pid = ipc.pid ? parseInt(ipc.pid, 10) : 0;
            const winAddr = ipc.address ? String(ipc.address) : "";
            const rk = "win:" + (winAddr || (String(pid) + ":" + i));
            let iconSrc = "";
            if (cls) {
                if (root._iconCache[cls] !== undefined) {
                    iconSrc = root._iconCache[cls];
                } else {
                    const desk = DesktopEntries.heuristicLookup(cls);
                    iconSrc = (desk && desk.icon) ? Quickshell.iconPath(desk.icon, true) : "";
                    root._iconCache[cls] = iconSrc;
                }
            }
            nextPayloads[rk] = tl;
            winDescriptors.push({
                rowKey: rk,
                cls: cls,
                title: title,
                wsId: tl.workspace ? tl.workspace.id : 0,
                pid: pid,
                winAddr: winAddr,
                iconSrc: iconSrc
            });
        }

        const trayDescriptors = [];
        const trays = SystemTray.items.values;
        for (let j = 0; j < trays.length; j++) {
            const it = trays[j];
            if (!it) continue;
            const rawId = String(it.id || "");
            const rk = "tray:" + rawId + ":" + j;
            nextPayloads[rk] = it;
            trayDescriptors.push({
                rowKey: rk,
                rawId: rawId,
                label: String(it.tooltipTitle || it.title || rawId || "Tray App"),
                iconSrc: it.icon || ""
            });
        }

        const built = ModelBuilder.buildUnifiedRows({
            windows: winDescriptors,
            trays: trayDescriptors,
            processes: root.processes || [],
            pidTreeStats: root.pidTreeStats || ({}),
            filterText: root.filterText,
            sortBy: root.sortBy,
            sortAsc: root.sortAsc,
            groupAppsOpen: root.groupAppsOpen,
            groupBgOpen: root.groupBgOpen,
            expandedAppPids: root.expandedAppPids,
            anomalies: root.procAnomalies,
            selectedRowKey: root.selectedRowKey
        });

        if (built.selectedRowInfo) root.selectedRowInfo = built.selectedRowInfo;
        root.appPayloads = nextPayloads;
        root.appTreePids = built.treePids;

        const rows = built.rows;
        for (let i = 0; i < rows.length; i++) {
            if (i < unifiedModel.count) {
                if (!ModelBuilder.sameRow(unifiedModel.get(i), rows[i])) {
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
        if (Number(pid || 0) > 0) TaskMonitor.fetchProcDetails(pid);
    }

    function clearSelection() {
        root.selectedRowKey = "";
        root.selectedRowInfo = ({});
        root.confirmKillKey = "";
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

    // -------- NovaIsland keyboard interface --------
    function focusContent(ch) {
        if (root.focusedMetric.length > 0) root.focusedMetric = "";
        if (procView && typeof procView.focusSearch === "function") procView.focusSearch(ch);
    }

    function handleEscape() {
        if (root.focusedMetric.length > 0) {
            if (focusLoader.item && typeof focusLoader.item.clearPin === "function" && focusLoader.item.clearPin()) {
                return true;
            }
            root.focusedMetric = "";
            return true;
        }
        if (procView && typeof procView.closeContextMenu === "function" && procView.closeContextMenu()) {
            return true;
        }
        if (procView && typeof procView.clearSearch === "function" && procView.clearSearch()) {
            return true;
        }
        if (root.selectedRowKey.length > 0) {
            root.clearSelection();
            return true;
        }
        return false;
    }

    property var _pendingPeakCmd: null

    function findRowInModel(pid, name) {
        const wantPid = (pid !== undefined && pid !== null && !isNaN(Number(pid))) ? Math.floor(Number(pid)) : 0;
        const wantName = String(name || "").trim().toLowerCase();
        let fallback = null;
        for (let i = 0; i < unifiedModel.count; i++) {
            const row = unifiedModel.get(i);
            if (!row || row.rowKind === "section") continue;
            if (wantPid > 0 && Number(row.pid || 0) === wantPid) return row;
            if (wantName.length > 0) {
                const t = String(row.title || "").toLowerCase();
                const c = String(row.comm || "").toLowerCase();
                const b = String(row.badge || "").toLowerCase();
                if (c === wantName || t === wantName) return row;
                if (!fallback && (t.indexOf(wantName) !== -1 || c.indexOf(wantName) !== -1 || b.indexOf(wantName) !== -1)) {
                    fallback = row;
                }
            }
        }
        return fallback;
    }

    function applyExternalMonitorCommand() {
        root.focusedMetric = IslandState.monitorFocusMetric || "";
        const extFilter = String(IslandState.monitorFilterText || "");
        if (extFilter !== root.filterText) {
            if (procView && typeof procView.setSearchText === "function") {
                procView.setSearchText(extFilter);
            } else {
                root.filterText = extFilter;
            }
        }
        root.drainExternalMonitorCommands();
    }

    function drainExternalMonitorCommands() {
        const q = IslandState.monitorCommandQueue;
        if (!Array.isArray(q) || q.length === 0) return;
        IslandState.monitorCommandQueue = [];
        for (let i = 0; i < q.length; i++) {
            const cmd = q[i];
            if (!cmd || typeof cmd !== "object") continue;
            const kind = String(cmd.kind || "");
            if (kind === "focus_peak") {
                const targetMetric = String(cmd.metric || root.focusedMetric || "cpu");
                root.focusedMetric = targetMetric;
                if (cmd.range) {
                    IslandState.monitorRange = String(cmd.range);
                }
                if (focusLoader.status === Loader.Ready && focusLoader.item && typeof focusLoader.item.applyPeakCommand === "function") {
                    root._pendingPeakCmd = null;
                    focusLoader.item.applyPeakCommand(cmd);
                } else {
                    root._pendingPeakCmd = cmd;
                }
                continue;
            }
            if (kind === "list_processes") {
                root.focusedMetric = "";
                if (cmd.sort && ["cpu", "ram", "disk", "net", "gpu", "name"].indexOf(String(cmd.sort)) !== -1) {
                    root.sortBy = String(cmd.sort);
                    root.sortAsc = (root.sortBy === "name");
                }
                if (cmd.query !== undefined) {
                    const qText = String(cmd.query || "");
                    if (procView && typeof procView.setSearchText === "function") procView.setSearchText(qText);
                    else root.filterText = qText;
                }
                root.syncUnifiedModel();
                continue;
            }
            if (kind === "expand_process") {
                root.focusedMetric = "";
                root.syncUnifiedModel();
                const row = root.findRowInModel(cmd.pid, cmd.name);
                const targetPid = Number((row && row.pid) || cmd.pid || 0);
                if (targetPid > 0) {
                    const k = String(targetPid);
                    const copy = Object.assign({}, root.expandedAppPids);
                    copy[k] = (cmd.expanded === undefined || cmd.expanded === null) ? !copy[k] : Boolean(cmd.expanded);
                    root.expandedAppPids = copy;
                    root.syncUnifiedModel();
                    if (row && procView && typeof procView.scrollToRowKey === "function") {
                        procView.scrollToRowKey(row.rowKey);
                    }
                }
                continue;
            }
            if (kind === "inspect_process") {
                root.focusedMetric = "";
                if (cmd.clear === true) {
                    root.clearSelection();
                    continue;
                }
                root.syncUnifiedModel();
                const row = root.findRowInModel(cmd.pid, cmd.name);
                if (row) {
                    root.selectedRowKey = ""; // force selection open even if already selected
                    root.selectRow(
                        row.rowKey, row.rowKind, row.pid, row.title || row.comm,
                        row.badge, row.winAddr, row.isTray, row.state,
                        row.cpu, row.rssKb, row.diskBps, row.netBps,
                        row.netRxBps, row.netTxBps, row.gpu, row.vramKb
                    );
                    if (procView && typeof procView.scrollToRowKey === "function") {
                        procView.scrollToRowKey(row.rowKey);
                    }
                }
                continue;
            }
            if (kind === "open_menu") {
                root.focusedMetric = "";
                if (cmd.close === true) {
                    if (procView && typeof procView.closeContextMenu === "function") procView.closeContextMenu();
                    continue;
                }
                root.syncUnifiedModel();
                const row = root.findRowInModel(cmd.pid, cmd.name);
                if (row && procView && typeof procView.openContextMenuForRowKey === "function") {
                    procView.openContextMenuForRowKey(row.rowKey);
                }
                continue;
            }
            if (kind === "process_action") {
                if (procView && typeof procView.closeContextMenu === "function") procView.closeContextMenu();
                root.syncUnifiedModel();
                const row = root.findRowInModel(cmd.pid, cmd.name);
                const targetPid = Number((row && row.pid) || cmd.pid || 0);
                const act = String(cmd.menuAction || "");
                if (act === "focus_window" && row) {
                    root.focusSelectedWindow(row.rowKey);
                } else if (act === "suspend" && targetPid > 1) {
                    root.toggleSuspendPid(targetPid, false);
                } else if (act === "resume" && targetPid > 1) {
                    root.toggleSuspendPid(targetPid, true);
                } else if (act === "efficiency" && targetPid > 1) {
                    root.setEfficiencyMode(targetPid);
                } else if (act === "priority" && targetPid > 1) {
                    root.setProcessNice(targetPid, Number(cmd.nice || 0));
                } else if (act === "end_task" && targetPid > 1) {
                    root.endTaskImmediate(targetPid, "TERM");
                } else if (act === "end_tree" && targetPid > 1) {
                    const pids = (row && root.appTreePids[row.rowKey]) ? root.appTreePids[row.rowKey] : [targetPid];
                    root.endTreeImmediate(pids);
                }
            }
        }
    }

    Component.onCompleted: {
        Hyprland.refreshToplevels();
        TaskMonitor.ensureRunning();
        root.applyExternalMonitorCommand();
        root.syncUnifiedModel();
        toplevelSyncTimer.restart();
    }

    Connections {
        target: IslandState
        function onMonitorCommandSerialChanged() {
            root.applyExternalMonitorCommand();
        }
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "apps") {
                root.confirmKillKey = "";
                Hyprland.refreshToplevels();
                TaskMonitor.ensureRunning();
                if (root.focusedMetric === "") {
                    root.syncUnifiedModel();
                }
                toplevelSyncTimer.restart();
            }
        }
    }

    // ======================== LAYOUT ========================
    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: 8
        anchors.bottomMargin: 12
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 8

        // 1. Always-pinned 5 telemetry cards (borderless glass)
        TaskSparkStrip {
            tm: root
            focusedMetric: root.focusedMetric
            onMetricClicked: metricId => {
                root.focusedMetric = (root.focusedMetric === metricId) ? "" : metricId;
            }
        }

        // 2. Main Area: Processes (with scoped search bar) + Info Pane OR Focused Metric History
        TaskProcessesView {
            id: procView
            visible: root.focusedMetric === ""
            Layout.fillWidth: true
            Layout.fillHeight: true
            tm: root
            unifiedModel: unifiedModel
        }

        Loader {
            id: focusLoader
            active: root.focusedMetric.length > 0
            visible: active
            Layout.fillWidth: true
            Layout.fillHeight: true
            onLoaded: {
                if (root._pendingPeakCmd && item && typeof item.applyPeakCommand === "function") {
                    const pending = root._pendingPeakCmd;
                    root._pendingPeakCmd = null;
                    Qt.callLater(() => {
                        if (focusLoader.item && typeof focusLoader.item.applyPeakCommand === "function") {
                            focusLoader.item.applyPeakCommand(pending);
                        }
                    });
                }
            }
            sourceComponent: Component {
                MonitorFocusView {
                    tm: root
                    metric: root.focusedMetric
                    onCloseRequested: Qt.callLater(() => { root.focusedMetric = ""; })
                    onFilterProcessRequested: procName => {
                        if (procView && typeof procView.setSearchText === "function") {
                            procView.setSearchText(procName);
                        } else {
                            root.filterText = procName;
                        }
                        Qt.callLater(() => { root.focusedMetric = ""; });
                    }
                }
            }
        }
    }
}
