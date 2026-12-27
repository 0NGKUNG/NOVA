import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "TaskChartUtils.js" as Charts
import "MonitorHistory.js" as History

// Hybrid interactive metric focus view shown below TaskSparkStrip when a card is clicked.
// Left: clickable 60-point history chart + compact hardware breakdown.
// Right: live or time-travel top consumers snapshot + clickable recent spike pills.
RowLayout {
    id: focusRoot

    required property var tm
    required property string metric // "cpu" | "memory" | "disk" | "network" | "gpu"

    signal closeRequested()
    signal filterProcessRequested(string procName)

    property int hoverIdx: -1
    property int pinnedIdx: -1
    property string activeRange: "3m" // "3m" | "15m" | "1h" | "24h"
    property var remoteSamples: []
    property int remoteMaxPts: 60
    property bool loadingRange: false
    readonly property int activeIdx: pinnedIdx >= 0 ? pinnedIdx : hoverIdx
    readonly property bool isInspecting: activeIdx >= 0
    readonly property bool isRemoteRange: activeRange !== "3m"
    readonly property int chartMaxPts: isRemoteRange ? Math.max(2, remoteMaxPts) : History.HISTORY_MAX

    readonly property var activeMeta: {
        const _tick = tm.historyTick;
        return focusRoot.isRemoteRange ? (focusRoot.remoteSamples || []) : (tm.historyMeta || []);
    }

    function seriesFromMeta(key) {
        const m = focusRoot.activeMeta || [];
        const out = [];
        for (let i = 0; i < m.length; i++) {
            const e = m[i];
            if (!e) { out.push(0); continue; }
            if (key === "cpu") out.push(Number(e.cpu || 0));
            else if (key === "memory") out.push(Number(e.ram || 0));
            else if (key === "gpu") out.push(Number(e.gpu || 0));
            else if (key === "diskRead") out.push(Number(e.diskReadMb || 0));
            else if (key === "diskWrite") out.push(Number(e.diskWriteMb || 0));
            else if (key === "netRx") out.push(Number(e.netRxKb || 0));
            else if (key === "netTx") out.push(Number(e.netTxKb || 0));
            else out.push(0);
        }
        return out;
    }

    readonly property var sCpu: isRemoteRange ? seriesFromMeta("cpu") : (tm.cpuHist || [])
    readonly property var sRam: isRemoteRange ? seriesFromMeta("memory") : (tm.ramHist || [])
    readonly property var sGpu: isRemoteRange ? seriesFromMeta("gpu") : (tm.gpuHist || [])
    readonly property var sDiskRead: isRemoteRange ? seriesFromMeta("diskRead") : (tm.diskReadHist || [])
    readonly property var sDiskWrite: isRemoteRange ? seriesFromMeta("diskWrite") : (tm.diskWriteHist || [])
    readonly property var sNetRx: isRemoteRange ? seriesFromMeta("netRx") : (tm.netRxHist || [])
    readonly property var sNetTx: isRemoteRange ? seriesFromMeta("netTx") : (tm.netTxHist || [])

    readonly property real diskCap: Math.max(5, Math.max(Charts.dynamicCap(sDiskRead, 4, 1.25), Charts.dynamicCap(sDiskWrite, 4, 1.25)))
    readonly property real netCap: Math.max(256, Math.max(Charts.dynamicCap(sNetRx, 200, 1.25), Charts.dynamicCap(sNetTx, 200, 1.25)))

    function selectRange(r) {
        const next = (r === "15m" || r === "1h" || r === "24h") ? r : "3m";
        if (focusRoot.activeRange === next && next === "3m") return;
        focusRoot.activeRange = next;
        focusRoot.hoverIdx = -1;
        focusRoot.pinnedIdx = -1;
        if (next === "3m") {
            focusRoot.loadingRange = false;
            mainChart.requestPaint();
            return;
        }
        focusRoot.loadingRange = true;
        TaskMonitor.fetchHistoryRange(next, res => {
            if (focusRoot.activeRange !== next) return;
            focusRoot.loadingRange = false;
            if (res && res.ok && Array.isArray(res.samples)) {
                focusRoot.remoteMaxPts = Number(res.maxPts || 90);
                focusRoot.remoteSamples = res.samples;
            } else {
                focusRoot.remoteSamples = [];
            }
            mainChart.requestPaint();
        });
    }

    readonly property color accentCol: {
        if (metric === "cpu") return Theme.accent;
        if (metric === "memory") return Theme.mauve;
        if (metric === "gpu") return Theme.pink;
        if (metric === "disk") return Theme.yellow;
        return Theme.green;
    }

    readonly property string metricLabel: {
        if (metric === "cpu") return "CPU";
        if (metric === "memory") return "Memory";
        if (metric === "gpu") return "GPU";
        if (metric === "disk") return "Disk I/O";
        return "Network";
    }

    readonly property string hardwareSub: {
        const si = tm.staticInfo || ({});
        if (metric === "cpu") return (si.cpuModel || "CPU") + " · " + (si.cpuCores || 0) + "C / " + (si.cpuThreads || 0) + "T";
        if (metric === "memory") return tm.ramTotalGb.toFixed(1) + " GB RAM · " + (Number(si.zramTotalKb || 0) / 1048576).toFixed(0) + " GB ZRAM";
        if (metric === "gpu") return (si.gpuModel || "Graphics") + " (" + (tm.gpuDriver || "drm") + ")";
        if (metric === "disk") return (si.disks && si.disks.length > 0) ? String(si.disks[0].model) : "NVMe Storage";
        return "Interface: " + (si.wifiIface || "—");
    }

    readonly property var currentSeries: {
        if (metric === "cpu") return focusRoot.sCpu;
        if (metric === "memory") return focusRoot.sRam;
        if (metric === "gpu") return focusRoot.sGpu;
        if (metric === "disk") return focusRoot.sDiskRead;
        return focusRoot.sNetRx;
    }
    readonly property int currentSeriesLen: currentSeries ? currentSeries.length : 0

    readonly property var snapInfo: {
        const _tick = tm.historyTick;
        if (!focusRoot.isInspecting) return { entry: null, snapEntry: null, exact: false, offset: -1 };
        return History.findSnapshotForIndex(focusRoot.activeMeta || [], focusRoot.activeIdx);
    }

    readonly property var recentSpikes: {
        const _tick = tm.historyTick;
        return History.topSpikesForMetric(focusRoot.activeMeta || [], focusRoot.metric, 3);
    }

    readonly property var spikeIndices: {
        const arr = [];
        for (let i = 0; i < recentSpikes.length; i++) arr.push(recentSpikes[i].index);
        return arr;
    }

    readonly property var consumersList: {
        const _tick = tm.historyTick;
        if (focusRoot.isInspecting) {
            const se = focusRoot.snapInfo.snapEntry;
            if (se && se.top && Array.isArray(se.top[focusRoot.metric])) {
                return se.top[focusRoot.metric];
            }
            return [];
        }
        const liveTop = History.extractTopConsumers(tm.processes || [], 7);
        return liveTop[focusRoot.metric] || [];
    }

    function formatEntryValue(entry) {
        if (!entry) return "—";
        if (focusRoot.metric === "cpu") return Math.round(Number(entry.cpu || 0)) + "%";
        if (focusRoot.metric === "memory") return Number(entry.ramGb || 0).toFixed(1) + " GB (" + Math.round(Number(entry.ram || 0)) + "%)";
        if (focusRoot.metric === "gpu") return Math.round(Number(entry.gpu || 0)) + "%";
        if (focusRoot.metric === "disk") return tm.formatRateShort(Number(entry.diskMb || 0) * 1048576);
        return tm.formatRateShort(Number(entry.netKb || 0) * 1024);
    }

    function formatSpikeValue(val) {
        const v = Number(val || 0);
        if (focusRoot.metric === "cpu" || focusRoot.metric === "memory" || focusRoot.metric === "gpu") return Math.round(v) + "%";
        if (focusRoot.metric === "disk") return tm.formatRateShort(v * 1048576);
        return tm.formatRateShort(v * 1024);
    }

    function liveValueText() {
        if (focusRoot.metric === "cpu") return Math.round(tm.cpuPct) + "%";
        if (focusRoot.metric === "memory") return Math.round(tm.ramPct) + "%";
        if (focusRoot.metric === "gpu") return Math.round(tm.gpuPct) + "%";
        if (focusRoot.metric === "disk") return tm.formatRateShort(tm.diskReadBps + tm.diskWriteBps);
        return tm.formatRateShort(tm.netRxBps + tm.netTxBps);
    }

    function clearPin() {
        if (focusRoot.pinnedIdx >= 0) {
            focusRoot.pinnedIdx = -1;
            return true;
        }
        return false;
    }

    onMetricChanged: {
        focusRoot.hoverIdx = -1;
        focusRoot.pinnedIdx = -1;
        if (focusRoot.metric === "disk") TaskMonitor.fetchNvmeSmart(false);
        if (visible) mainChart.requestPaint();
    }
    onActiveIdxChanged: if (visible) mainChart.requestPaint()
    onVisibleChanged: {
        if (visible) {
            if (focusRoot.metric === "disk") TaskMonitor.fetchNvmeSmart(false);
            mainChart.requestPaint();
        }
    }
    Component.onCompleted: {
        if (focusRoot.metric === "disk") TaskMonitor.fetchNvmeSmart(false);
    }

    spacing: 10

    // Left Pane: Interactive History Chart + Compact Hardware Breakdown
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 11
        color: Theme.surfaceCard
        border.width: 1
        border.color: Theme.surfaceBorderSubtle
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 9

            // Header
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 8

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    RowLayout {
                        spacing: 7
                        Rectangle { width: 7; height: 7; radius: 4; color: focusRoot.accentCol }
                        Text {
                            text: focusRoot.metricLabel
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                        }

                        // LIVE / PINNED / HOVER badge
                        Rectangle {
                            implicitWidth: badgeTxt.implicitWidth + 10
                            implicitHeight: 16
                            radius: 5
                            color: focusRoot.pinnedIdx >= 0
                                ? Theme.alpha(focusRoot.accentCol, 0.22)
                                : (focusRoot.isInspecting ? Theme.alpha(Theme.textWhite, 0.14) : Theme.alpha(Theme.green, 0.16))
                            Text {
                                id: badgeTxt
                                anchors.centerIn: parent
                                text: focusRoot.pinnedIdx >= 0
                                    ? ("PINNED " + ((focusRoot.snapInfo.entry && focusRoot.snapInfo.entry.timeLabel) || ""))
                                    : (focusRoot.isInspecting
                                        ? ((focusRoot.snapInfo.entry && focusRoot.snapInfo.entry.timeLabel) || "")
                                        : "LIVE")
                                color: focusRoot.pinnedIdx >= 0 ? focusRoot.accentCol : (focusRoot.isInspecting ? Theme.textPrimary : Theme.green)
                                font.family: Theme.fontUI
                                font.pixelSize: 8
                                font.weight: Font.Bold
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: focusRoot.hardwareSub
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }
                }

                // Range switcher (3m · 15m · 1h · 24h)
                Row {
                    spacing: 3
                    Repeater {
                        model: ["3m", "15m", "1h", "24h"]
                        delegate: Rectangle {
                            id: rngBtn
                            required property string modelData
                            readonly property bool active: focusRoot.activeRange === rngBtn.modelData
                            implicitWidth: rngTxt.implicitWidth + 10
                            implicitHeight: 20
                            radius: 5
                            color: rngBtn.active
                                ? Theme.alpha(focusRoot.accentCol, 0.22)
                                : (rm.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.06))
                            border.width: rngBtn.active ? 1 : 0
                            border.color: focusRoot.accentCol
                            Text {
                                id: rngTxt
                                anchors.centerIn: parent
                                text: rngBtn.modelData
                                color: rngBtn.active ? focusRoot.accentCol : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: rngBtn.active ? Font.Bold : Font.Medium
                            }
                            MouseArea {
                                id: rm
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: focusRoot.selectRange(rngBtn.modelData)
                            }
                        }
                    }
                }

                // Active / Live readout
                Text {
                    text: focusRoot.isInspecting ? focusRoot.formatEntryValue(focusRoot.snapInfo.entry) : focusRoot.liveValueText()
                    color: focusRoot.accentCol
                    font.family: Theme.fontUI
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                }

                // Reset pin button
                Rectangle {
                    visible: focusRoot.pinnedIdx >= 0
                    implicitWidth: liveBtnTxt.implicitWidth + 12
                    implicitHeight: 22
                    radius: 6
                    color: liveBtnMouse.containsMouse ? Theme.alpha(Theme.green, 0.24) : Theme.alpha(Theme.green, 0.14)
                    Text {
                        id: liveBtnTxt
                        anchors.centerIn: parent
                        text: "Live ↺"
                        color: Theme.green
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        id: liveBtnMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: focusRoot.pinnedIdx = -1
                    }
                }

                // Back to Processes button
                Rectangle {
                    implicitWidth: backTxt.implicitWidth + 12
                    implicitHeight: 22
                    radius: 6
                    color: backMouse.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.08)
                    Text {
                        id: backTxt
                        anchors.centerIn: parent
                        text: "← Processes"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Medium
                    }
                    MouseArea {
                        id: backMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: focusRoot.closeRequested()
                    }
                }
            }

            // Interactive 60-sample Chart
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: false
                Layout.minimumHeight: 158
                Layout.preferredHeight: 164
                radius: 9
                color: Theme.alpha(Theme.textWhite, 0.05)
                clip: true

                Canvas {
                    id: mainChart
                    anchors.fill: parent
                    anchors.margins: 4

                    Connections {
                        target: focusRoot.tm
                        function onHistoryTickChanged() {
                            if (focusRoot.visible && !focusRoot.isRemoteRange) mainChart.requestPaint();
                        }
                    }
                    onWidthChanged: if (focusRoot.visible) requestPaint()
                    onHeightChanged: if (focusRoot.visible) requestPaint()
                    Component.onCompleted: if (focusRoot.visible) requestPaint()

                    onPaint: {
                        const grid = Theme.toCanvasRgba(Theme.textWhite, 0.06);
                        const opts = {
                            maxPts: focusRoot.chartMaxPts,
                            activeIdx: focusRoot.activeIdx,
                            spikeIndices: focusRoot.spikeIndices,
                            spikeColor: Theme.toCanvasRgba(focusRoot.accentCol, 0.90),
                            guideColor: Theme.toCanvasRgba(Theme.textWhite, 0.28)
                        };
                        if (focusRoot.metric === "cpu") {
                            Charts.drawMainChart(mainChart, focusRoot.sCpu, Theme.toCanvasRgba(Theme.accent, 0.95), Theme.toCanvasRgba(Theme.accent, 0.18), null, "", "", 100, grid, opts);
                        } else if (focusRoot.metric === "memory") {
                            Charts.drawMainChart(mainChart, focusRoot.sRam, Theme.toCanvasRgba(Theme.mauve, 0.95), Theme.toCanvasRgba(Theme.mauve, 0.18), null, "", "", 100, grid, opts);
                        } else if (focusRoot.metric === "gpu") {
                            Charts.drawMainChart(mainChart, focusRoot.sGpu, Theme.toCanvasRgba(Theme.pink, 0.95), Theme.toCanvasRgba(Theme.pink, 0.18), null, "", "", 100, grid, opts);
                        } else if (focusRoot.metric === "disk") {
                            Charts.drawMainChart(mainChart, focusRoot.sDiskRead, Theme.toCanvasRgba(Theme.cyan, 0.95), Theme.toCanvasRgba(Theme.cyan, 0.16), focusRoot.sDiskWrite, Theme.toCanvasRgba(Theme.yellow, 0.95), Theme.toCanvasRgba(Theme.yellow, 0.16), focusRoot.diskCap, grid, opts);
                        } else {
                            Charts.drawMainChart(mainChart, focusRoot.sNetRx, Theme.toCanvasRgba(Theme.green, 0.95), Theme.toCanvasRgba(Theme.green, 0.16), focusRoot.sNetTx, Theme.toCanvasRgba(Theme.accent, 0.95), Theme.toCanvasRgba(Theme.accent, 0.14), focusRoot.netCap, grid, opts);
                        }
                    }
                }

                // Subtle overlay legend / interaction hint
                Row {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.margins: 8
                    spacing: 10

                    Text {
                        visible: focusRoot.metric === "disk"
                        text: "● Read   ● Write"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }
                    Text {
                        visible: focusRoot.metric === "network"
                        text: "● Down   ● Up"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }
                    Text {
                        visible: !focusRoot.isInspecting && focusRoot.currentSeriesLen > 1
                        text: "Hover or click graph to inspect"
                        color: Theme.textDim
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }
                }

                // Top-right Y-axis scale cap
                Text {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: 8
                    text: {
                        if (focusRoot.metric === "disk") return Math.round(focusRoot.diskCap) + " MB/s";
                        if (focusRoot.metric === "network") return focusRoot.tm.formatRateShort(focusRoot.netCap * 1024);
                        return "100%";
                    }
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Medium
                }

                // Bottom time-span labels (oldest -> Now)
                Text {
                    visible: focusRoot.activeMeta && focusRoot.activeMeta.length > 1
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.margins: 7
                    text: {
                        const m = focusRoot.activeMeta;
                        return (m && m.length > 0 && m[0].timeLabel) ? String(m[0].timeLabel) : "";
                    }
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                }
                Text {
                    visible: focusRoot.activeMeta && focusRoot.activeMeta.length > 0
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    anchors.margins: 7
                    text: focusRoot.loadingRange ? "Loading…" : (focusRoot.isRemoteRange ? focusRoot.activeRange : "Now")
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                }

                MouseArea {
                    anchors.fill: mainChart
                    hoverEnabled: true
                    cursorShape: Qt.CrossCursor
                    onPositionChanged: mouse => {
                        focusRoot.hoverIdx = History.indexFromX(mouse.x, width, focusRoot.currentSeriesLen, focusRoot.chartMaxPts);
                    }
                    onExited: focusRoot.hoverIdx = -1
                    onClicked: mouse => {
                        const idx = History.indexFromX(mouse.x, width, focusRoot.currentSeriesLen, focusRoot.chartMaxPts);
                        if (idx < 0) return;
                        focusRoot.pinnedIdx = (focusRoot.pinnedIdx === idx) ? -1 : idx;
                    }
                }
            }

            // Hardware breakdown: CPU
            ColumnLayout {
                visible: focusRoot.metric === "cpu"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 6

                Text { text: "LOGICAL CORES (" + focusRoot.tm.corePcts.length + ")"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 7
                    rowSpacing: 5
                    columnSpacing: 5

                    Repeater {
                        model: focusRoot.tm.corePcts
                        delegate: Rectangle {
                            required property int index
                            required property var modelData
                            readonly property int val: Math.max(0, Math.min(100, Number(modelData || 0)))
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            implicitHeight: 42
                            radius: 6
                            color: Theme.alpha(Theme.textWhite, 0.055)
                            clip: true

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: Math.max(2, Math.round((parent.height - 14) * (parent.val / 100.0)))
                                bottomLeftRadius: 6
                                bottomRightRadius: 6
                                color: parent.val >= 75
                                    ? Theme.alpha(Theme.red, 0.28)
                                    : (parent.val >= 40 ? Theme.alpha(Theme.yellow, 0.25) : Theme.alpha(Theme.accent, 0.23))
                            }
                            Text { anchors.top: parent.top; anchors.topMargin: 2; anchors.left: parent.left; anchors.leftMargin: 4; text: "C" + index; color: Theme.textMuted; font.family: Theme.fontIcon; font.pixelSize: 8 }
                            Text { anchors.bottom: parent.bottom; anchors.bottomMargin: 3; anchors.horizontalCenter: parent.horizontalCenter; text: parent.val + "%"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                        }
                    }
                }

                Item { Layout.fillHeight: true }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 6
                    Repeater {
                        model: [
                            { l: "CLOCK", v: focusRoot.tm.cpuGhz.toFixed(2) + " GHz" },
                            { l: "TEMP", v: focusRoot.tm.tempC > 0 ? (focusRoot.tm.tempC + "°C") : "—" },
                            { l: "THREADS", v: String(focusRoot.tm.threadsTotal) },
                            { l: "UPTIME", v: focusRoot.tm.formatUptime(focusRoot.tm.uptimeSec) }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 36; radius: 7; color: Theme.alpha(Theme.textWhite, 0.055)
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }
            }

            // Hardware breakdown: Memory
            ColumnLayout {
                visible: focusRoot.metric === "memory"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Text { text: "COMPOSITION"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Bold }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 14
                        radius: 6
                        color: Theme.alpha(Theme.textWhite, 0.06)
                        clip: true
                        readonly property real tot: Math.max(0.1, focusRoot.tm.ramTotalGb)
                        Row {
                            anchors.fill: parent
                            Rectangle { height: parent.height; width: parent.width * Math.min(1, focusRoot.tm.ramUsedGb / parent.parent.tot); topLeftRadius: 6; bottomLeftRadius: 6; color: Theme.mauve }
                            Rectangle { height: parent.height; width: parent.width * Math.min(1 - focusRoot.tm.ramUsedGb / parent.parent.tot, focusRoot.tm.cachedGb / parent.parent.tot); color: Theme.alpha(Theme.accent, 0.40) }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 14
                        Text { text: "● In use: " + focusRoot.tm.ramUsedGb.toFixed(1) + " GB"; color: Theme.mauve; font.family: Theme.fontUI; font.pixelSize: 10 }
                        Text { text: "● Cached: " + focusRoot.tm.cachedGb.toFixed(1) + " GB"; color: Theme.accent; font.family: Theme.fontUI; font.pixelSize: 10 }
                        Text { text: "● Free: " + Math.max(0, focusRoot.tm.ramTotalGb - focusRoot.tm.ramUsedGb).toFixed(1) + " GB"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 10 }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Text { text: "ZRAM / SWAP (" + focusRoot.tm.swapUsedGb.toFixed(2) + " / " + focusRoot.tm.swapTotalGb.toFixed(1) + " GB)"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Bold }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 10
                        radius: 5
                        color: Theme.alpha(Theme.textWhite, 0.06)
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: focusRoot.tm.swapTotalGb > 0 ? parent.width * Math.min(1, focusRoot.tm.swapUsedGb / focusRoot.tm.swapTotalGb) : 0
                            radius: 5
                            color: Theme.cyan
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // Hardware breakdown: GPU
            ColumnLayout {
                visible: focusRoot.metric === "gpu"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: [
                            { l: "ACTIVE CLOCK", v: focusRoot.tm.gpuCurMhz + " / " + focusRoot.tm.gpuMaxMhz + " MHz", c: Theme.pink },
                            { l: "RESIDENT VRAM", v: (focusRoot.tm.gpuVramKb / 1024).toFixed(0) + " MB", c: Theme.textPrimary },
                            { l: "DRIVER", v: (focusRoot.tm.gpuDriver || "drm").toUpperCase(), c: Theme.textSecondary }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 48; radius: 7; color: Theme.alpha(Theme.textWhite, 0.055)
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 2
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: modelData.c; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }

                Text {
                    text: "GPU ENGINES"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                    font.weight: Font.Bold
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: {
                            const e = focusRoot.tm.gpuEngines || ({});
                            return [
                                { l: "RENDER / 3D", v: Number(e.render || 0), c: Theme.pink },
                                { l: "VIDEO", v: Number(e.video || 0), c: Theme.cyan },
                                { l: "COPY", v: Number(e.copy || 0), c: Theme.yellow },
                                { l: "COMPUTE", v: Number(e.compute || 0), c: Theme.mauve }
                            ];
                        }
                        delegate: Rectangle {
                            id: engCard
                            required property var modelData
                            readonly property real pct: Math.max(0, Math.min(100, Number(modelData.v || 0)))
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            implicitHeight: 40
                            radius: 6
                            color: Theme.alpha(Theme.textWhite, 0.05)
                            clip: true

                            Rectangle {
                                anchors.left: parent.left
                                anchors.bottom: parent.bottom
                                height: 3
                                width: Math.round(parent.width * (engCard.pct / 100.0))
                                color: engCard.modelData.c
                            }

                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: engCard.modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 7; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: engCard.pct.toFixed(engCard.pct > 0 && engCard.pct < 10 ? 1 : 0) + "%"; color: engCard.pct > 0 ? engCard.modelData.c : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }

                Text {
                    text: "GPU readings include compositor rendering (Hyprland) alongside apps on Wayland."
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }

                Item { Layout.fillHeight: true }
            }

            // Hardware breakdown: Disk
            ColumnLayout {
                visible: focusRoot.metric === "disk"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: [
                            { l: "READ", v: focusRoot.tm.formatRateShort(focusRoot.tm.diskReadBps), c: Theme.cyan },
                            { l: "WRITE", v: focusRoot.tm.formatRateShort(focusRoot.tm.diskWriteBps), c: Theme.yellow },
                            { l: "ACTIVE", v: Math.round(focusRoot.tm.diskActivePct) + "%", c: Theme.textPrimary },
                            { l: "TEMP", v: focusRoot.tm.nvmeTempC > 0 ? (focusRoot.tm.nvmeTempC + "°C") : "—", c: Theme.textPrimary }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 46; radius: 7; color: Theme.alpha(Theme.textWhite, 0.055)
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: modelData.c; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Text {
                        text: "ROOT (/) · " + Number(focusRoot.tm.staticInfo.rootUsedGb || 0).toFixed(1) + " / " + Number(focusRoot.tm.staticInfo.rootTotalGb || 0).toFixed(1) + " GB (" + (focusRoot.tm.staticInfo.rootUsePct || 0) + "%)"
                        color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Bold
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 11
                        radius: 6
                        color: Theme.alpha(Theme.textWhite, 0.06)
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: parent.width * Math.min(1, Number(focusRoot.tm.staticInfo.rootUsePct || 0) / 100.0)
                            radius: 6
                            color: Theme.yellow
                        }
                    }
                }

                // NVMe SMART Health (from UDisks2, no root required)
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    visible: !!(focusRoot.tm.nvmeSmart && focusRoot.tm.nvmeSmart.ok)

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "NVME SMART HEALTH"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 8
                            font.weight: Font.Bold
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            readonly property string st: String((focusRoot.tm.nvmeSmart && focusRoot.tm.nvmeSmart.selftestStatus) || "")
                            visible: st.length > 0
                            text: "Self-test: " + st
                            color: st === "success" ? Theme.green : Theme.yellow
                            font.family: Theme.fontUI
                            font.pixelSize: 8
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Repeater {
                            model: {
                                const s = focusRoot.tm.nvmeSmart || ({});
                                const hp = Number(s.healthPct || 0);
                                const me = Number(s.mediaErrors || 0);
                                return [
                                    { l: "HEALTH", v: hp + "%", c: hp >= 80 ? Theme.green : (hp >= 50 ? Theme.yellow : Theme.red) },
                                    { l: "SPARE", v: Number(s.availSpare || 0) + "%", c: Theme.textPrimary },
                                    { l: "POWER-ON", v: Number(s.powerOnHours || 0) + " h", c: Theme.textPrimary },
                                    { l: "WRITTEN", v: Number(s.totalWrittenTb || 0).toFixed(1) + " TB", c: Theme.yellow },
                                    { l: "ERRORS", v: String(me), c: me === 0 ? Theme.green : Theme.red }
                                ];
                            }
                            delegate: Rectangle {
                                required property var modelData
                                Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 38; radius: 6; color: Theme.alpha(Theme.textWhite, 0.05)
                                ColumnLayout {
                                    anchors.centerIn: parent; spacing: 1
                                    Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 7; font.weight: Font.Bold }
                                    Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: modelData.c; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // Hardware breakdown: Network
            ColumnLayout {
                visible: focusRoot.metric === "network"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: [
                            { l: "DOWNLOAD", v: focusRoot.tm.formatRateShort(focusRoot.tm.netRxBps), c: Theme.green },
                            { l: "UPLOAD", v: focusRoot.tm.formatRateShort(focusRoot.tm.netTxBps), c: Theme.accent },
                            { l: "INTERFACE", v: focusRoot.tm.staticInfo.wifiIface || "—", c: Theme.textPrimary },
                            { l: "SIGNAL", v: focusRoot.tm.wifiSignalPct > 0 ? (focusRoot.tm.wifiSignalPct + "%") : "—", c: Theme.green }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 46; radius: 7; color: Theme.alpha(Theme.textWhite, 0.055)
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: modelData.c; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Text { text: "WI-FI SIGNAL QUALITY"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Bold }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 11
                        radius: 6
                        color: Theme.alpha(Theme.textWhite, 0.06)
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: parent.width * Math.min(1, focusRoot.tm.wifiSignalPct / 100.0)
                            radius: 6
                            color: Theme.green
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }
        }
    }

    // Right Pane: Top Consumers (Live or Snapshot at selected point) + Recent Spike Pills
    Rectangle {
        Layout.preferredWidth: 345
        Layout.minimumWidth: 320
        Layout.maximumWidth: 365
        Layout.fillHeight: true
        radius: 11
        color: Theme.surfaceCard
        border.width: 1
        border.color: Theme.surfaceBorderSubtle
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 8

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: focusRoot.isInspecting
                        ? ("AT " + ((focusRoot.snapInfo.entry && focusRoot.snapInfo.entry.timeLabel) || "—") + " · " + focusRoot.formatEntryValue(focusRoot.snapInfo.entry))
                        : ("LIVE TOP " + focusRoot.metricLabel.toUpperCase() + " CONSUMERS")
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    elide: Text.ElideRight
                }

                Text {
                    visible: focusRoot.isInspecting
                    text: {
                        if (!focusRoot.snapInfo.snapEntry) return "No process snapshot captured yet";
                        if (focusRoot.snapInfo.exact) return "Exact snapshot from this moment";
                        const stepSec = focusRoot.activeRange === "24h" ? 600 : (focusRoot.activeRange === "1h" ? 30 : (focusRoot.activeRange === "15m" ? 10 : 3));
                        const approxSec = focusRoot.snapInfo.offset * stepSec;
                        const distTxt = approxSec >= 60 ? (Math.round(approxSec / 60) + "m") : (approxSec + "s");
                        return "Nearest snapshot (~" + distTxt + " away · " + focusRoot.snapInfo.snapEntry.timeLabel + ")";
                    }
                    color: focusRoot.snapInfo.exact ? Theme.green : (focusRoot.snapInfo.snapEntry ? Theme.yellow : Theme.textMuted)
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }

                Text {
                    visible: !focusRoot.isInspecting
                    text: "Click any process to filter in Processes"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }

            // Consumers list
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4

                Repeater {
                    model: focusRoot.consumersList

                    delegate: Rectangle {
                        id: procItem
                        required property var modelData
                        readonly property real barPct: Math.max(0, Math.min(100, Number(modelData.pct || 0)))

                        Layout.fillWidth: true
                        implicitHeight: 30
                        radius: 7
                        color: pHover.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.045)
                        clip: true

                        // Proportional usage bar behind row + crisp 2px left accent strip
                        Rectangle {
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            width: Math.round(parent.width * (procItem.barPct / 100.0))
                            radius: 7
                            color: Theme.alpha(focusRoot.accentCol, 0.16)
                        }
                        Rectangle {
                            visible: procItem.barPct > 0
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            width: 2
                            color: focusRoot.accentCol
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 9
                            anchors.rightMargin: 9
                            spacing: 6

                            Text {
                                Layout.fillWidth: true
                                text: String(procItem.modelData.comm || "")
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            Text {
                                text: String(procItem.modelData.pid || "")
                                color: Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                            }

                            Text {
                                text: String(procItem.modelData.label || "")
                                color: focusRoot.accentCol
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }

                        MouseArea {
                            id: pHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const name = String(procItem.modelData.comm || "");
                                if (name.length > 0) focusRoot.filterProcessRequested(name);
                            }
                        }
                    }
                }

                // Empty state
                Item {
                    visible: focusRoot.consumersList.length === 0
                    Layout.fillWidth: true
                    implicitHeight: 120

                    Text {
                        anchors.centerIn: parent
                        text: focusRoot.isInspecting ? "No heavy consumers recorded" : "No active consumers"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }
                }
            }

            Item { Layout.fillHeight: true }

            // Recent Spikes footer
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 5

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.alpha(Theme.textWhite, 0.08)
                }

                Text {
                    text: "RECENT SPIKES"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                    font.weight: Font.Bold
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 5
                    visible: focusRoot.recentSpikes.length > 0

                    Repeater {
                        model: focusRoot.recentSpikes

                        delegate: Rectangle {
                            id: spikePill
                            required property var modelData
                            readonly property bool active: focusRoot.pinnedIdx === modelData.index

                            implicitWidth: spikeTxt.implicitWidth + 12
                            implicitHeight: 22
                            radius: 6
                            color: spikePill.active
                                ? Theme.alpha(focusRoot.accentCol, 0.24)
                                : (sMouse.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.06))
                            border.width: spikePill.active ? 1 : 0
                            border.color: focusRoot.accentCol

                            Text {
                                id: spikeTxt
                                anchors.centerIn: parent
                                text: "⚡ " + modelData.timeLabel + " · " + focusRoot.formatSpikeValue(modelData.value)
                                color: spikePill.active ? focusRoot.accentCol : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: sMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    focusRoot.pinnedIdx = (focusRoot.pinnedIdx === spikePill.modelData.index) ? -1 : spikePill.modelData.index;
                                }
                            }
                        }
                    }
                }

                Text {
                    visible: focusRoot.recentSpikes.length === 0
                    text: "No notable spikes captured in the current window"
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }
        }
    }
}
