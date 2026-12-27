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
    readonly property int preferredHeight: 580
    property var panelWindow: null

    // View & UI state
    property string subView: "processes" // "processes" | "services" | "connections" | "startup"
    property string focusedMetric: ""    // "" | "cpu" | "memory" | "disk" | "network" | "gpu"
    property var _iconCache: ({})
    property string sortBy: "cpu"        // "cpu" | "ram" | "disk" | "gpu" | "name"
    property bool sortAsc: false
    property string filterText: ""
    property bool inspectorOpen: true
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
            if (!root.listMoving && root.subView === "processes" && root.focusedMetric === "") {
                root.syncUnifiedModel();
            }
        }
        function onExtraActionCompleted() {
            postActionRefresh.restart();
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
        id: postActionRefresh
        interval: 450
        onTriggered: {
            root.sendSample();
            if (root.subView === "services") TaskMonitor.fetchServices();
            else if (root.subView === "connections") TaskMonitor.fetchConnections();
            else if (root.subView === "startup") TaskMonitor.fetchStartup();
        }
    }

    onSubViewChanged: {
        root.confirmKillKey = "";
        if (subView !== "processes") root.focusedMetric = "";
        if (subView === "services") TaskMonitor.fetchServices();
        else if (subView === "connections") TaskMonitor.fetchConnections();
        else if (subView === "startup") TaskMonitor.fetchStartup();
        else if (subView === "processes" && root.focusedMetric === "") root.syncUnifiedModel();
    }

    onFocusedMetricChanged: {
        if (root.focusedMetric === "" && root.subView === "processes") {
            root.syncUnifiedModel();
        }
    }

    onFilterTextChanged: if (subView === "processes") root.syncUnifiedModel()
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

    function cycleSampleRate() {
        TaskMonitor.cycleSampleRate();
    }

    // -------- NovaIsland keyboard interface --------
    function stepSubTab(delta) {
        const order = ["processes", "services", "connections", "startup"];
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
                if (root.subView === "processes" && root.focusedMetric === "") {
                    root.syncUnifiedModel();
                }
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
                        ? Theme.alpha(Theme.textWhite, 0.20)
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
                            if (modelData.id === "processes" && root.focusedMetric.length > 0) {
                                root.focusedMetric = "";
                            }
                            root.subView = modelData.id;
                            IslandState.navZone = "sub";
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Inline Search Pill
            Rectangle {
                visible: !(root.subView === "processes" && root.focusedMetric.length > 0)
                Layout.preferredWidth: 230
                Layout.preferredHeight: 26
                radius: 8
                color: Theme.surfaceCard
                border.width: 1
                border.color: filterInput.activeFocus ? Theme.selectionBg : Theme.surfaceChip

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
                            selectionColor: Theme.selectionBg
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
                visible: root.subView === "processes" && root.focusedMetric === ""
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
                visible: root.subView === "processes" && root.focusedMetric === ""
                width: 28; height: 26; radius: 7
                color: root.inspectorOpen ? Theme.accentTint : (insMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard)
                border.width: root.inspectorOpen ? 1 : 0
                border.color: Theme.alpha(Theme.accent, 0.27)
                Text {
                    anchors.centerIn: parent
                    text: "󰡎"
                    color: root.inspectorOpen ? Theme.accent : Theme.textSecondary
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
                focusedMetric: root.focusedMetric
                onMetricClicked: metricId => {
                    root.focusedMetric = (root.focusedMetric === metricId) ? "" : metricId;
                }
            }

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
                active: root.subView === "processes" && root.focusedMetric.length > 0
                visible: active
                Layout.fillWidth: true
                Layout.fillHeight: true
                sourceComponent: Component {
                    MonitorFocusView {
                        tm: root
                        metric: root.focusedMetric
                        onCloseRequested: Qt.callLater(() => { root.focusedMetric = ""; })
                        onFilterProcessRequested: procName => {
                            filterInput.text = procName;
                            root.filterText = procName;
                            Qt.callLater(() => { root.focusedMetric = ""; });
                        }
                    }
                }
            }
        }

        Loader {
            active: root.subView === "services"
            visible: active
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: Component { TaskServicesView { tm: root } }
        }

        Loader {
            active: root.subView === "connections"
            visible: active
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: Component { TaskConnectionsView { tm: root } }
        }

        Loader {
            active: root.subView === "startup"
            visible: active
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: Component { TaskStartupView { tm: root } }
        }

        // 3. Bottom Status Bar
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.minimumHeight: 26
            Layout.preferredHeight: 26
            Layout.maximumHeight: 26
            radius: 8
            color: Theme.alpha(Theme.textWhite, 0.06)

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
                    color: rateMouse.containsMouse ? Theme.alpha(Theme.textWhite, 0.13) : "transparent"
                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 4
                        Rectangle { width: 5; height: 5; radius: 3; color: root.paused ? Theme.yellow : Theme.accent }
                        Text {
                            id: rateTxt
                            text: root.paused ? "Paused" : ("Updates every " + (root.sampleIntervalMs % 1000 === 0 ? (root.sampleIntervalMs / 1000.0).toFixed(0) : (root.sampleIntervalMs / 1000.0).toFixed(1)) + "s")
                            color: root.paused ? Theme.yellow : Theme.textSecondary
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
                    color: pauseMouse.containsMouse ? Theme.islandPill : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: root.paused ? "▶" : "⏸"
                        color: root.paused ? Theme.green : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }
                    MouseArea {
                        id: pauseMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: root.togglePaused()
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
