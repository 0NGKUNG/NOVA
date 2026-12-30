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
            if (typeof focusRoot === "undefined" || !focusRoot || focusRoot.activeRange !== next) return;
            focusRoot.loadingRange = false;
            if (res && res.ok && Array.isArray(res.samples)) {
                focusRoot.remoteMaxPts = Number(res.maxPts || 90);
                focusRoot.remoteSamples = res.samples;
            } else {
                focusRoot.remoteSamples = [];
            }
            if (typeof mainChart !== "undefined" && mainChart) mainChart.requestPaint();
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

            MonitorHardwareBreakdown {
                tm: focusRoot.tm
                metric: focusRoot.metric
            }
        }
    }

    // ================= RIGHT PANE =================
    MonitorMomentSidebar {
        tm: focusRoot.tm
        metric: focusRoot.metric
        accentCol: focusRoot.accentCol
        isPinned: focusRoot.isPinned
        isInspecting: focusRoot.isInspecting
        pinnedIdx: focusRoot.pinnedIdx
        activeMeta: focusRoot.activeMeta
        activeRange: focusRoot.activeRange
        snapInfo: focusRoot.snapInfo
        consumersList: focusRoot.consumersList
        recentSpikes: focusRoot.recentSpikes
        onJumpToPeakRequested: focusRoot.jumpToPeak()
        onStepPinRequested: delta => focusRoot.stepPin(delta)
        onClearPinRequested: focusRoot.pinnedTsMs = -1
        onPinIndexRequested: idx => focusRoot.pinIndex(idx)
        onFilterProcessRequested: procName => focusRoot.filterProcessRequested(procName)
    }
}
