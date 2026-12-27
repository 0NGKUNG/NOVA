import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "TaskChartUtils.js" as Charts
import "MonitorHistory.js" as History

// Hybrid interactive metric focus view shown below TaskSparkStrip when a card is clicked.
// Left: clean 1-row header + segmented range bar + Pause button + balanced fillHeight gradient chart
//       with floating tooltip + bottom-anchored compact hardware breakdown.
// Right: live or follow-moment top consumers ListView + Peak/Prev/Next/Live controls + spike pills.
RowLayout {
    id: focusRoot

    required property var tm
    required property string metric // "cpu" | "memory" | "disk" | "network" | "gpu"

    signal closeRequested()
    signal filterProcessRequested(string procName)

    property int hoverIdx: -1
    property double pinnedTsMs: -1
    property real pointerX: 0
    property string activeRange: "3m" // "3m" | "15m" | "1h" | "24h"
    property var remoteSamples: []
    property int remoteMaxPts: 60
    property bool loadingRange: false
    property var _pendingPeakCmd: null

    readonly property bool isRemoteRange: activeRange !== "3m"
    readonly property int chartMaxPts: isRemoteRange ? Math.max(2, remoteMaxPts) : History.HISTORY_MAX

    readonly property var activeMeta: {
        const _tick = tm.historyTick;
        return focusRoot.isRemoteRange ? (focusRoot.remoteSamples || []) : (tm.historyMeta || []);
    }

    readonly property int pinnedIdx: focusRoot.pinnedTsMs > 0
        ? History.findIndexByTs(focusRoot.activeMeta, focusRoot.pinnedTsMs)
        : -1
    readonly property int activeIdx: focusRoot.pinnedIdx >= 0 ? focusRoot.pinnedIdx : focusRoot.hoverIdx
    readonly property bool isPinned: focusRoot.pinnedIdx >= 0
    readonly property bool isInspecting: focusRoot.activeIdx >= 0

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
        if (metric === "cpu") return (si.cpuModel || "CPU") + " · " + (si.cpuCores || 0) + "C/" + (si.cpuThreads || 0) + "T";
        if (metric === "memory") return tm.ramTotalGb.toFixed(0) + " GB RAM · " + (Number(si.zramTotalKb || 0) / 1048576).toFixed(0) + " GB ZRAM";
        if (metric === "gpu") return (si.gpuModel || "Graphics") + " · " + (tm.gpuDriver || "drm");
        if (metric === "disk") return (si.disks && si.disks.length > 0) ? String(si.disks[0].model) : "NVMe Storage";
        return si.wifiIface || "Network";
    }

    readonly property var currentSeries: {
        if (metric === "cpu") return focusRoot.sCpu;
        if (metric === "memory") return focusRoot.sRam;
        if (metric === "gpu") return focusRoot.sGpu;
        if (metric === "disk") return focusRoot.sDiskRead;
        return focusRoot.sNetRx;
    }
    readonly property int currentSeriesLen: currentSeries ? currentSeries.length : 0

    readonly property var chartStats: {
        const _tick = tm.historyTick;
        if (metric === "disk") {
            const combined = [];
            for (let i = 0; i < sDiskRead.length; i++) combined.push(Number(sDiskRead[i] || 0) + Number(sDiskWrite[i] || 0));
            return Charts.computeStats(combined);
        }
        if (metric === "network") {
            const combined = [];
            for (let i = 0; i < sNetRx.length; i++) combined.push(Number(sNetRx[i] || 0) + Number(sNetTx[i] || 0));
            return Charts.computeStats(combined);
        }
        return Charts.computeStats(currentSeries);
    }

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
        const liveTop = History.extractTopConsumers(tm.processes || [], 8);
        return liveTop[focusRoot.metric] || [];
    }

    function pinIndex(idx) {
        const m = focusRoot.activeMeta || [];
        if (idx < 0 || idx >= m.length || !m[idx]) return;
        const ts = Number(m[idx].tsMs) || -1;
        if (ts <= 0) return;
        focusRoot.pinnedTsMs = (focusRoot.pinnedTsMs === ts) ? -1 : ts;
    }

    function stepPin(delta) {
        const m = focusRoot.activeMeta || [];
        if (m.length === 0 || focusRoot.pinnedIdx < 0) return;
        const nextIdx = Math.max(0, Math.min(m.length - 1, focusRoot.pinnedIdx + delta));
        if (m[nextIdx] && Number(m[nextIdx].tsMs) > 0) {
            focusRoot.pinnedTsMs = Number(m[nextIdx].tsMs);
        }
    }

    function jumpToPeak() {
        const m = focusRoot.activeMeta || [];
        if (m.length === 0) return;
        let bestIdx = 0;
        let bestVal = -1;
        let bestHasTop = false;
        for (let i = 0; i < m.length; i++) {
            const e = m[i];
            if (!e) continue;
            const v = History.metricValueForEntry(e, focusRoot.metric);
            const ht = !!(e.hasTop && e.top);
            if (v > bestVal || (v === bestVal && ht && !bestHasTop)) {
                bestVal = v;
                bestIdx = i;
                bestHasTop = ht;
            }
        }
        if (m[bestIdx] && Number(m[bestIdx].tsMs) > 0) {
            focusRoot.pinnedTsMs = Number(m[bestIdx].tsMs);
        }
    }

    function selectRange(r) {
        const next = (r === "15m" || r === "1h" || r === "24h") ? r : "3m";
        if (focusRoot.activeRange === next && next === "3m") return;
        focusRoot.activeRange = next;
        focusRoot.hoverIdx = -1;
        focusRoot.pinnedTsMs = -1;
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
            if (focusRoot._pendingPeakCmd) {
                const pending = focusRoot._pendingPeakCmd;
                focusRoot._pendingPeakCmd = null;
                focusRoot._applyPeakStep(pending);
            }
        });
    }

    function _applyPeakStep(cmd) {
        if (!cmd || typeof cmd !== "object") return;
        const step = String(cmd.step || "").trim().toLowerCase();
        if (step === "clear") {
            focusRoot.clearPin();
            return;
        }
        if (step === "prev") {
            if (!focusRoot.isPinned) focusRoot.jumpToPeak();
            else focusRoot.stepPin(-1);
            return;
        }
        if (step === "next") {
            if (!focusRoot.isPinned) focusRoot.jumpToPeak();
            else focusRoot.stepPin(1);
            return;
        }
        const wantIdx = Math.max(1, Math.min(3, Math.floor(Number(cmd.peakIndex || 1))));
        const spikes = focusRoot.recentSpikes || [];
        if (spikes.length >= wantIdx && spikes[wantIdx - 1]) {
            focusRoot.pinIndex(spikes[wantIdx - 1].index);
        } else {
            focusRoot.jumpToPeak();
        }
    }

    function applyPeakCommand(cmd) {
        if (!cmd || typeof cmd !== "object") return;
        const wantRange = String(cmd.range || "").trim().toLowerCase();
        if ((wantRange === "3m" || wantRange === "15m" || wantRange === "1h" || wantRange === "24h") && wantRange !== focusRoot.activeRange) {
            focusRoot._pendingPeakCmd = cmd;
            focusRoot.selectRange(wantRange);
            if (wantRange === "3m") {
                const pending = focusRoot._pendingPeakCmd;
                focusRoot._pendingPeakCmd = null;
                focusRoot._applyPeakStep(pending);
            }
            return;
        }
        focusRoot._applyPeakStep(cmd);
    }

    function formatStatVal(val) {
        const v = Number(val || 0);
        if (focusRoot.metric === "cpu" || focusRoot.metric === "memory" || focusRoot.metric === "gpu") return Math.round(v) + "%";
        if (focusRoot.metric === "disk") return tm.formatRateShort(v * 1048576);
        return tm.formatRateShort(v * 1024);
    }

    function formatEntryValue(entry) {
        if (!entry) return "—";
        if (focusRoot.metric === "cpu") return Math.round(Number(entry.cpu || 0)) + "%";
        if (focusRoot.metric === "memory") return Number(entry.ramGb || 0).toFixed(1) + " GB · " + Math.round(Number(entry.ram || 0)) + "%";
        if (focusRoot.metric === "gpu") return Math.round(Number(entry.gpu || 0)) + "%";
        if (focusRoot.metric === "disk") {
            return "R " + tm.formatRateShort(Number(entry.diskReadMb || 0) * 1048576)
                + " · W " + tm.formatRateShort(Number(entry.diskWriteMb || 0) * 1048576);
        }
        return "↓ " + tm.formatRateShort(Number(entry.netRxKb || 0) * 1024)
            + " · ↑ " + tm.formatRateShort(Number(entry.netTxKb || 0) * 1024);
    }

    function tooltipXForIdx(idx, chartW, tipW) {
        const n = focusRoot.currentSeriesLen;
        if (n < 1 || chartW <= 0) return 8;
        const stepX = chartW / Math.max(1, focusRoot.chartMaxPts - 1);
        const ox = Math.max(0, chartW - (n - 1) * stepX);
        const px = ox + idx * stepX;
        const placeLeft = px > chartW * 0.60;
        const rawX = placeLeft ? (px - tipW - 10) : (px + 10);
        return Math.max(6, Math.min(chartW - tipW - 6, Math.round(rawX)));
    }

    function clearPin() {
        if (focusRoot.pinnedTsMs > 0) {
            focusRoot.pinnedTsMs = -1;
            return true;
        }
        return false;
    }

    onMetricChanged: {
        focusRoot.hoverIdx = -1;
        focusRoot.pinnedTsMs = -1;
        if (focusRoot.metric === "disk") TaskMonitor.fetchNvmeSmart(false);
        if (visible) mainChart.requestPaint();
    }

    Connections {
        target: IslandState
        function onMonitorCommandSerialChanged() {
            if (IslandState.monitorRange && IslandState.monitorRange !== focusRoot.activeRange) {
                focusRoot.selectRange(IslandState.monitorRange);
            }
        }
    }
    onActiveIdxChanged: if (visible) mainChart.requestPaint()
    onPinnedIdxChanged: if (visible) mainChart.requestPaint()
    onActiveMetaChanged: if (visible) mainChart.requestPaint()
    onVisibleChanged: {
        if (visible) {
            if (focusRoot.metric === "disk") TaskMonitor.fetchNvmeSmart(false);
            mainChart.requestPaint();
        }
    }
    Component.onCompleted: {
        if (focusRoot.metric === "disk") TaskMonitor.fetchNvmeSmart(false);
        if (IslandState.monitorRange && IslandState.monitorRange !== focusRoot.activeRange) {
            focusRoot.selectRange(IslandState.monitorRange);
        }
    }

    spacing: 10

    // ================= LEFT PANE =================
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 11
        color: Theme.surfaceCard
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            // Clean 1-row Header: dot + title + inline hardware model  |  segmented range bar + Pause button
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 8

                Rectangle {
                    width: 8
                    height: 8
                    radius: 4
                    color: focusRoot.accentCol
                }

                Text {
                    text: focusRoot.metricLabel
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                Text {
                    Layout.fillWidth: true
                    text: focusRoot.hardwareSub
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }

                // Segmented range switcher (3m | 15m | 1h | 24h)
                Rectangle {
                    implicitWidth: rngRow.implicitWidth + 6
                    implicitHeight: 24
                    radius: 7
                    color: Theme.alpha(Theme.textWhite, 0.05)

                    Row {
                        id: rngRow
                        anchors.centerIn: parent
                        spacing: 2

                        Repeater {
                            model: ["3m", "15m", "1h", "24h"]
                            delegate: Rectangle {
                                id: rngBtn
                                required property string modelData
                                readonly property bool active: focusRoot.activeRange === rngBtn.modelData

                                implicitWidth: rngTxt.implicitWidth + 12
                                implicitHeight: 18
                                radius: 5
                                color: rngBtn.active
                                    ? Theme.alpha(focusRoot.accentCol, 0.22)
                                    : (rm.containsMouse ? Theme.islandPillHover : "transparent")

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
                }

                // Pause / Resume toggle right next to 3m..24h
                Rectangle {
                    width: 24
                    height: 24
                    radius: 7
                    color: focusRoot.tm.paused
                        ? Theme.alpha(Theme.yellow, 0.22)
                        : (pauseBtnM.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.05))

                    Text {
                        anchors.centerIn: parent
                        text: focusRoot.tm.paused ? "▶" : "⏸"
                        color: focusRoot.tm.paused ? Theme.yellow : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }

                    MouseArea {
                        id: pauseBtnM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: focusRoot.tm.togglePaused()
                    }
                }
            }

            // Hero Interactive Gradient Chart (fills all remaining vertical space cleanly)
            Rectangle {
                id: chartFrame
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 168
                radius: 10
                color: Theme.surfaceRecessed
                clip: true

                Canvas {
                    id: mainChart
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    anchors.topMargin: 2
                    anchors.bottomMargin: 2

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
                        const grid = Theme.toCanvasRgba(Theme.textWhite, 0.08);
                        const opts = {
                            maxPts: focusRoot.chartMaxPts,
                            padTop: 24,
                            padBottom: 18,
                            activeIdx: focusRoot.activeIdx,
                            spikeIndices: focusRoot.spikeIndices,
                            spikeColor: Theme.toCanvasRgba(focusRoot.accentCol, 0.90),
                            guideColor: Theme.toCanvasRgba(focusRoot.isPinned ? focusRoot.accentCol : Theme.textWhite, focusRoot.isPinned ? 0.55 : 0.30)
                        };
                        if (focusRoot.metric === "cpu") {
                            Charts.drawMainChart(mainChart, focusRoot.sCpu, Theme.toCanvasRgba(Theme.accent, 0.95), Theme.toCanvasRgba(Theme.accent, 0.28), null, "", "", 100, grid, opts);
                        } else if (focusRoot.metric === "memory") {
                            Charts.drawMainChart(mainChart, focusRoot.sRam, Theme.toCanvasRgba(Theme.mauve, 0.95), Theme.toCanvasRgba(Theme.mauve, 0.28), null, "", "", 100, grid, opts);
                        } else if (focusRoot.metric === "gpu") {
                            Charts.drawMainChart(mainChart, focusRoot.sGpu, Theme.toCanvasRgba(Theme.pink, 0.95), Theme.toCanvasRgba(Theme.pink, 0.28), null, "", "", 100, grid, opts);
                        } else if (focusRoot.metric === "disk") {
                            Charts.drawMainChart(mainChart, focusRoot.sDiskRead, Theme.toCanvasRgba(Theme.cyan, 0.95), Theme.toCanvasRgba(Theme.cyan, 0.24), focusRoot.sDiskWrite, Theme.toCanvasRgba(Theme.yellow, 0.95), Theme.toCanvasRgba(Theme.yellow, 0.22), focusRoot.diskCap, grid, opts);
                        } else {
                            Charts.drawMainChart(mainChart, focusRoot.sNetRx, Theme.toCanvasRgba(Theme.green, 0.95), Theme.toCanvasRgba(Theme.green, 0.24), focusRoot.sNetTx, Theme.toCanvasRgba(Theme.accent, 0.95), Theme.toCanvasRgba(Theme.accent, 0.20), focusRoot.netCap, grid, opts);
                        }
                    }
                }

                // Top-left Peak / Avg & series legend
                Row {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.topMargin: 6
                    anchors.leftMargin: 9
                    spacing: 10

                    Text {
                        text: "Peak " + focusRoot.formatStatVal(focusRoot.chartStats.max)
                            + "  ·  Avg " + focusRoot.formatStatVal(focusRoot.chartStats.avg)
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Medium
                    }

                    Row {
                        visible: focusRoot.metric === "disk"
                        spacing: 8
                        Row {
                            spacing: 4
                            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: Theme.cyan }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Read"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                        }
                        Row {
                            spacing: 4
                            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: Theme.yellow }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Write"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                        }
                    }

                    Row {
                        visible: focusRoot.metric === "network"
                        spacing: 8
                        Row {
                            spacing: 4
                            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: Theme.green }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Down"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                        }
                        Row {
                            spacing: 4
                            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: Theme.accent }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Up"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                        }
                    }
                }

                // Right-edge Y-axis labels (cap, mid)
                Text {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: 6
                    anchors.rightMargin: 8
                    text: {
                        if (focusRoot.metric === "disk") return Math.round(focusRoot.diskCap) + " MB/s";
                        if (focusRoot.metric === "network") return focusRoot.tm.formatRateShort(focusRoot.netCap * 1024);
                        return "100%";
                    }
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                }
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    y: Math.round(26 + (chartFrame.height - 46) * 0.5 - 6)
                    text: {
                        if (focusRoot.metric === "disk") return (focusRoot.diskCap * 0.5).toFixed(1);
                        if (focusRoot.metric === "network") return focusRoot.tm.formatRateShort(focusRoot.netCap * 512);
                        return "50%";
                    }
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                }

                // Bottom time-span labels (oldest · midpoint · Now/range)
                Text {
                    visible: focusRoot.activeMeta && focusRoot.activeMeta.length > 1
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.bottomMargin: 4
                    anchors.leftMargin: 9
                    text: {
                        const m = focusRoot.activeMeta;
                        return (m && m.length > 0 && m[0].timeLabel) ? String(m[0].timeLabel) : "";
                    }
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                }
                Text {
                    visible: focusRoot.activeMeta && focusRoot.activeMeta.length >= 4
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottomMargin: 4
                    text: {
                        const m = focusRoot.activeMeta;
                        if (!m || m.length < 4) return "";
                        const mid = m[Math.floor(m.length / 2)];
                        return (mid && mid.timeLabel) ? String(mid.timeLabel) : "";
                    }
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                }
                Text {
                    visible: focusRoot.activeMeta && focusRoot.activeMeta.length > 0
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    anchors.bottomMargin: 4
                    anchors.rightMargin: 9
                    text: focusRoot.loadingRange ? "Loading…" : (focusRoot.isRemoteRange ? focusRoot.activeRange : (focusRoot.tm.paused ? "Paused" : "Now"))
                    color: focusRoot.tm.paused ? Theme.yellow : Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                }

                // Floating Frosted Glass Tooltip on hover / follow-moment pin (borderless)
                Rectangle {
                    id: tipCard
                    visible: focusRoot.isInspecting && !!focusRoot.snapInfo.entry
                    z: 10
                    y: 28
                    x: focusRoot.tooltipXForIdx(focusRoot.activeIdx, mainChart.width, width) + 6
                    width: Math.max(116, tipCol.implicitWidth + 20)
                    height: tipCol.implicitHeight + 14
                    radius: 9
                    color: Theme.glassPanel
                    clip: true

                    Rectangle {
                        anchors.fill: parent
                        radius: 9
                        color: focusRoot.isPinned ? Theme.alpha(Theme.textWhite, 0.14) : Theme.alpha(Theme.textWhite, 0.10)
                    }

                    Column {
                        id: tipCol
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        spacing: 3

                        Row {
                            spacing: 6

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 6
                                height: 6
                                radius: 3
                                color: focusRoot.accentCol
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: focusRoot.formatEntryValue(focusRoot.snapInfo.entry)
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.Bold
                            }

                            Rectangle {
                                visible: focusRoot.isPinned
                                anchors.verticalCenter: parent.verticalCenter
                                width: folTxt.implicitWidth + 8
                                height: 14
                                radius: 4
                                color: Theme.alpha(focusRoot.accentCol, 0.20)
                                Text {
                                    id: folTxt
                                    anchors.centerIn: parent
                                    text: "Pinned"
                                    color: focusRoot.accentCol
                                    font.family: Theme.fontUI
                                    font.pixelSize: 7
                                    font.weight: Font.Bold
                                }
                            }
                        }

                        Row {
                            spacing: 4

                            Text {
                                text: String((focusRoot.snapInfo.entry && focusRoot.snapInfo.entry.timeLabel) || "")
                                color: Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 8
                                font.weight: Font.Medium
                            }

                            Text {
                                text: focusRoot.isPinned ? "· Click to unpin" : "· Click to pin"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 8
                            }
                        }
                    }
                }

                MouseArea {
                    anchors.fill: mainChart
                    hoverEnabled: true
                    cursorShape: Qt.CrossCursor
                    onPositionChanged: mouse => {
                        focusRoot.pointerX = mouse.x;
                        focusRoot.hoverIdx = History.indexFromX(mouse.x, width, focusRoot.currentSeriesLen, focusRoot.chartMaxPts);
                    }
                    onExited: focusRoot.hoverIdx = -1
                    onClicked: mouse => {
                        const idx = History.indexFromX(mouse.x, width, focusRoot.currentSeriesLen, focusRoot.chartMaxPts);
                        focusRoot.pinIndex(idx);
                    }
                }
            }

            // ================= BOTTOM-ANCHORED HARDWARE BREAKDOWN =================

            // 1. CPU: Single-row vertical core bars + stats bar
            ColumnLayout {
                visible: focusRoot.metric === "cpu"
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 8

                Text {
                    text: "LOGICAL CORES (" + focusRoot.tm.corePcts.length + ")"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                    font.weight: Font.Bold
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 62
                    spacing: 4

                    Repeater {
                        model: focusRoot.tm.corePcts
                        delegate: Rectangle {
                            id: coreBar
                            required property int index
                            required property var modelData
                            readonly property int val: Math.max(0, Math.min(100, Number(modelData || 0)))
                            readonly property color barCol: val >= 75 ? Theme.red : (val >= 40 ? Theme.yellow : Theme.accent)

                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 5
                            color: Theme.alpha(Theme.textWhite, 0.05)
                            clip: true

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: Math.max(3, Math.round((parent.height - 16) * (coreBar.val / 100.0)))
                                radius: 4
                                color: Theme.alpha(coreBar.barCol, 0.34)
                            }
                            Text {
                                anchors.top: parent.top
                                anchors.topMargin: 3
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "C" + coreBar.index
                                color: Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 7
                            }
                            Text {
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 3
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: String(coreBar.val)
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 8
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: [
                            { l: "CLOCK", v: focusRoot.tm.cpuGhz.toFixed(2) + " GHz" },
                            { l: "TEMP", v: focusRoot.tm.tempC > 0 ? (focusRoot.tm.tempC + "°C") : "—" },
                            { l: "THREADS", v: String(focusRoot.tm.threadsTotal) },
                            { l: "PROCS", v: String(focusRoot.tm.procsTotal) },
                            { l: "UPTIME", v: focusRoot.tm.formatUptime(focusRoot.tm.uptimeSec) }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            implicitHeight: 38
                            radius: 7
                            color: Theme.alpha(Theme.textWhite, 0.05)
                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 7; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }
            }

            // 2. Memory: Composition + ZRAM bars
            ColumnLayout {
                visible: focusRoot.metric === "memory"
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 10

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 5
                    Text { text: "MEMORY COMPOSITION"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 12
                        radius: 6
                        color: Theme.alpha(Theme.textWhite, 0.06)
                        clip: true
                        readonly property real tot: Math.max(0.1, focusRoot.tm.ramTotalGb)
                        Row {
                            anchors.fill: parent
                            Rectangle { height: parent.height; width: parent.width * Math.min(1, focusRoot.tm.ramUsedGb / parent.parent.tot); topLeftRadius: 6; bottomLeftRadius: 6; color: Theme.mauve }
                            Rectangle { height: parent.height; width: parent.width * Math.min(1 - focusRoot.tm.ramUsedGb / parent.parent.tot, focusRoot.tm.cachedGb / parent.parent.tot); color: Theme.alpha(Theme.accent, 0.45) }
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
                    spacing: 5
                    Text { text: "ZRAM / SWAP · " + focusRoot.tm.swapUsedGb.toFixed(2) + " / " + focusRoot.tm.swapTotalGb.toFixed(1) + " GB"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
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
            }

            // 3. GPU: Slim Clock/VRAM/Driver pills + 4 Engine bars
            ColumnLayout {
                visible: focusRoot.metric === "gpu"
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: [
                            { l: "ACTIVE CLOCK", v: focusRoot.tm.gpuCurMhz + " / " + focusRoot.tm.gpuMaxMhz + " MHz", c: Theme.pink },
                            { l: "RESIDENT VRAM", v: (focusRoot.tm.gpuVramKb / 1024).toFixed(0) + " MB", c: Theme.textPrimary },
                            { l: "DRIVER", v: (focusRoot.tm.gpuDriver || "drm").toUpperCase(), c: Theme.textSecondary }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            implicitHeight: 38
                            radius: 7
                            color: Theme.alpha(Theme.textWhite, 0.05)
                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 7; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: modelData.c; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 5
                    Text { text: "GPU ENGINES"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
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
                                implicitHeight: 44
                                radius: 7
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
                                    Text { Layout.alignment: Qt.AlignHCenter; text: engCard.pct.toFixed(engCard.pct > 0 && engCard.pct < 10 ? 1 : 0) + "%"; color: engCard.pct > 0 ? engCard.modelData.c : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                                }
                            }
                        }
                    }
                }
            }

            // 4. Disk: Root bar + NVMe SMART Health
            ColumnLayout {
                visible: focusRoot.metric === "disk"
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 10

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 5
                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "ROOT (/) CAPACITY"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 8
                            font.weight: Font.Bold
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: Number(focusRoot.tm.staticInfo.rootUsedGb || 0).toFixed(1) + " / " + Number(focusRoot.tm.staticInfo.rootTotalGb || 0).toFixed(1) + " GB (" + (focusRoot.tm.staticInfo.rootUsePct || 0) + "%)"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 10
                        radius: 5
                        color: Theme.alpha(Theme.textWhite, 0.06)
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: parent.width * Math.min(1, Number(focusRoot.tm.staticInfo.rootUsePct || 0) / 100.0)
                            radius: 5
                            color: Theme.yellow
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 5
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
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                implicitHeight: 40
                                radius: 7
                                color: Theme.alpha(Theme.textWhite, 0.05)
                                ColumnLayout {
                                    anchors.centerIn: parent
                                    spacing: 1
                                    Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 7; font.weight: Font.Bold }
                                    Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: modelData.c; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.DemiBold }
                                }
                            }
                        }
                    }
                }
            }

            // 5. Network: Download / Upload + Wi-Fi Signal bar
            ColumnLayout {
                visible: focusRoot.metric === "network"
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: [
                            { l: "DOWNLOAD", v: focusRoot.tm.formatRateShort(focusRoot.tm.netRxBps), c: Theme.green },
                            { l: "UPLOAD", v: focusRoot.tm.formatRateShort(focusRoot.tm.netTxBps), c: Theme.accent }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            implicitHeight: 44
                            radius: 7
                            color: Theme.alpha(Theme.textWhite, 0.05)
                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 7; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: modelData.c; font.family: Theme.fontUI; font.pixelSize: 13; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 5
                    RowLayout {
                        Layout.fillWidth: true
                        Text { text: "WI-FI SIGNAL · " + (focusRoot.tm.staticInfo.wifiIface || "—"); color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                        Item { Layout.fillWidth: true }
                        Text { text: focusRoot.tm.wifiSignalPct > 0 ? (focusRoot.tm.wifiSignalPct + "%") : "—"; color: Theme.green; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 10
                        radius: 5
                        color: Theme.alpha(Theme.textWhite, 0.06)
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: parent.width * Math.min(1, focusRoot.tm.wifiSignalPct / 100.0)
                            radius: 5
                            color: Theme.green
                        }
                    }
                }
            }
        }
    }

    // ================= RIGHT PANE =================
    Rectangle {
        Layout.preferredWidth: 328
        Layout.minimumWidth: 310
        Layout.maximumWidth: 344
        Layout.fillHeight: true
        radius: 11
        color: Theme.surfaceCard
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 8

            // Follow-Moment / Live Header with Peak, Prev/Next step, and Live reset controls
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    Rectangle {
                        width: 6
                        height: 6
                        radius: 3
                        color: focusRoot.isPinned ? focusRoot.accentCol : (focusRoot.isInspecting ? Theme.textPrimary : Theme.green)
                    }

                    Text {
                        Layout.fillWidth: true
                        text: focusRoot.isPinned
                            ? ("FOLLOWING " + ((focusRoot.snapInfo.entry && focusRoot.snapInfo.entry.timeLabel) || "—"))
                            : (focusRoot.isInspecting
                                ? ("AT " + ((focusRoot.snapInfo.entry && focusRoot.snapInfo.entry.timeLabel) || "—"))
                                : "LIVE TOP CONSUMERS")
                        color: focusRoot.isPinned ? focusRoot.accentCol : Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }

                    // Jump to Peak pill when live
                    Rectangle {
                        visible: !focusRoot.isPinned && focusRoot.activeMeta.length > 0
                        implicitWidth: pkRow.implicitWidth + 12
                        implicitHeight: 19
                        radius: 5
                        color: pkM.containsMouse ? Theme.alpha(focusRoot.accentCol, 0.24) : Theme.alpha(Theme.textWhite, 0.06)
                        Row {
                            id: pkRow
                            anchors.centerIn: parent
                            spacing: 4
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 5
                                height: 5
                                radius: 3
                                color: focusRoot.accentCol
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Peak"
                                color: focusRoot.accentCol
                                font.family: Theme.fontUI
                                font.pixelSize: 8
                                font.weight: Font.Bold
                            }
                        }
                        MouseArea {
                            id: pkM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: focusRoot.jumpToPeak()
                        }
                    }

                    // Prev / Next / Live controls when following a moment
                    Row {
                        visible: focusRoot.isPinned
                        spacing: 3

                        Rectangle {
                            width: 19
                            height: 19
                            radius: 5
                            opacity: focusRoot.pinnedIdx > 0 ? 1.0 : 0.35
                            color: prevM.containsMouse && focusRoot.pinnedIdx > 0 ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.06)
                            Text { anchors.centerIn: parent; text: "◀"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 7 }
                            MouseArea {
                                id: prevM
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: focusRoot.pinnedIdx > 0
                                cursorShape: Qt.PointingHandCursor
                                onClicked: focusRoot.stepPin(-1)
                            }
                        }

                        Rectangle {
                            width: 19
                            height: 19
                            radius: 5
                            opacity: focusRoot.pinnedIdx < (focusRoot.activeMeta.length - 1) ? 1.0 : 0.35
                            color: nextM.containsMouse && focusRoot.pinnedIdx < (focusRoot.activeMeta.length - 1) ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.06)
                            Text { anchors.centerIn: parent; text: "▶"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 7 }
                            MouseArea {
                                id: nextM
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: focusRoot.pinnedIdx < (focusRoot.activeMeta.length - 1)
                                cursorShape: Qt.PointingHandCursor
                                onClicked: focusRoot.stepPin(1)
                            }
                        }

                        Rectangle {
                            implicitWidth: rstTxt.implicitWidth + 10
                            implicitHeight: 19
                            radius: 5
                            color: rstM.containsMouse ? Theme.alpha(Theme.green, 0.24) : Theme.alpha(Theme.green, 0.14)
                            Text {
                                id: rstTxt
                                anchors.centerIn: parent
                                text: "Live"
                                color: Theme.green
                                font.family: Theme.fontUI
                                font.pixelSize: 8
                                font.weight: Font.Bold
                            }
                            MouseArea {
                                id: rstM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: focusRoot.pinnedTsMs = -1
                            }
                        }
                    }
                }

                Text {
                    text: {
                        if (!focusRoot.isInspecting) return "Click any process to filter in Processes";
                        const valTxt = focusRoot.formatEntryValue(focusRoot.snapInfo.entry);
                        if (!focusRoot.snapInfo.snapEntry) return valTxt + " · No snapshot captured";
                        if (focusRoot.snapInfo.exact) return valTxt + " · Exact snapshot";
                        const stepSec = focusRoot.activeRange === "24h" ? 600 : (focusRoot.activeRange === "1h" ? 30 : (focusRoot.activeRange === "15m" ? 10 : 3));
                        const approxSec = focusRoot.snapInfo.offset * stepSec;
                        const distTxt = approxSec >= 60 ? (Math.round(approxSec / 60) + "m") : (approxSec + "s");
                        return valTxt + " · Nearest (~" + distTxt + " away)";
                    }
                    color: !focusRoot.isInspecting
                        ? Theme.textMuted
                        : (focusRoot.snapInfo.exact ? Theme.green : (focusRoot.snapInfo.snapEntry ? Theme.yellow : Theme.textMuted))
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }

            // Scrollable Consumers ListView
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Text {
                    visible: focusRoot.consumersList.length === 0
                    anchors.centerIn: parent
                    text: focusRoot.isInspecting ? "No heavy consumers recorded" : "No active consumers"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                }

                ListView {
                    anchors.fill: parent
                    visible: focusRoot.consumersList.length > 0
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    spacing: 4
                    model: focusRoot.consumersList

                    delegate: Rectangle {
                        id: procItem
                        required property var modelData
                        readonly property real barPct: Math.max(0, Math.min(100, Number(modelData.pct || 0)))

                        width: ListView.view.width
                        height: 30
                        radius: 7
                        color: pHover.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.04)
                        clip: true

                        Rectangle {
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            width: Math.round(parent.width * (procItem.barPct / 100.0))
                            radius: 7
                            color: Theme.alpha(focusRoot.accentCol, 0.14)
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
                            anchors.leftMargin: 10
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
                                font.pixelSize: 8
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
            }

            // Conditional Recent Spikes Picker (equal-width borderless cards, zero emoji)
            ColumnLayout {
                visible: focusRoot.recentSpikes.length > 0
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.surfaceBorderSubtle
                }

                Text {
                    text: "PEAK MOMENTS"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                    font.weight: Font.Bold
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: focusRoot.recentSpikes
                        delegate: Rectangle {
                            id: spikeCard
                            required property var modelData
                            readonly property bool active: focusRoot.pinnedIdx === modelData.index

                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            implicitHeight: 38
                            radius: 7
                            color: spikeCard.active
                                ? Theme.alpha(focusRoot.accentCol, 0.20)
                                : (sMouse.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.05))
                            clip: true

                            Rectangle {
                                visible: spikeCard.active
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 2
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 22
                                height: 2
                                radius: 1
                                color: focusRoot.accentCol
                            }

                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 1

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: focusRoot.formatStatVal(spikeCard.modelData.value)
                                    color: spikeCard.active ? focusRoot.accentCol : Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                }

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: String(spikeCard.modelData.timeLabel || "")
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 8
                                }
                            }

                            MouseArea {
                                id: sMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: focusRoot.pinIndex(spikeCard.modelData.index)
                            }
                        }
                    }
                }
            }
        }
    }
}
