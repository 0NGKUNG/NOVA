import QtQuick
import QtQuick.Layouts
import "../../../config"
import "TaskChartUtils.js" as Charts

// 5 equal-width live telemetry sparkline cards with a static Repeater (Canvas FBOs created once).
RowLayout {
    id: strip

    required property var tm
    property string focusedMetric: ""

    Layout.fillWidth: true
    Layout.fillHeight: false
    Layout.minimumHeight: 82
    Layout.preferredHeight: 82
    Layout.maximumHeight: 82
    spacing: 8

    signal metricClicked(string metricId)

    function accentFor(id) {
        if (id === "cpu") return Theme.accent;
        if (id === "memory") return Theme.mauve;
        if (id === "disk") return Theme.yellow;
        if (id === "network") return Theme.green;
        return Theme.pink;
    }

    function titleFor(id) {
        if (id === "cpu") return "CPU";
        if (id === "memory") return "Memory";
        if (id === "disk") return "Disk";
        if (id === "network") return "Network";
        return "GPU";
    }

    function histFor(id) {
        if (id === "cpu") return strip.tm.cpuHist;
        if (id === "memory") return strip.tm.ramHist;
        if (id === "disk") return strip.tm.diskHist;
        if (id === "network") return strip.tm.netHist;
        return strip.tm.gpuHist;
    }

    function capFor(id) {
        if (id === "disk") return Charts.dynamicCap(strip.tm.diskHist, 5.0, 1.2);
        if (id === "network") return Charts.dynamicCap(strip.tm.netHist, 256.0, 1.2);
        return 100;
    }

    function rightTagFor(id) {
        if (id === "cpu") return "100%";
        if (id === "memory") return strip.tm.ramTotalGb > 0 ? (strip.tm.ramTotalGb.toFixed(0) + " GB") : "100%";
        if (id === "disk") return Math.round(strip.capFor("disk")) + " MB/s";
        if (id === "network") return strip.tm.formatRateShort(strip.capFor("network") * 1024);
        return strip.tm.gpuDriver ? strip.tm.gpuDriver.toUpperCase() : "100%";
    }

    function valueFor(id) {
        if (id === "cpu") return String(Math.round(strip.tm.cpuPct));
        if (id === "memory") return strip.tm.ramUsedGb.toFixed(1);
        if (id === "disk") {
            const mbps = (strip.tm.diskReadBps + strip.tm.diskWriteBps) / 1048576.0;
            return mbps >= 10 ? mbps.toFixed(0) : mbps.toFixed(1);
        }
        if (id === "network") {
            const bps = strip.tm.netRxBps + strip.tm.netTxBps;
            return bps >= 1048576 ? (bps / 1048576).toFixed(1) : (bps >= 1024 ? Math.round(bps / 1024).toString() : "0");
        }
        return String(Math.round(strip.tm.gpuPct));
    }

    function unitFor(id) {
        if (id === "cpu" || id === "gpu") return "%";
        if (id === "memory") return "GB";
        if (id === "disk") return "MB/s";
        return (strip.tm.netRxBps + strip.tm.netTxBps) >= 1048576 ? "MB/s" : "KB/s";
    }

    function subFor(id) {
        if (id === "cpu") return strip.tm.cpuGhz.toFixed(2) + " GHz" + (strip.tm.tempC > 0 ? (" · " + strip.tm.tempC + "°C") : "");
        if (id === "memory") return Math.round(strip.tm.ramPct) + "% · Cache " + strip.tm.cachedGb.toFixed(1) + "G";
        if (id === "disk") return "Active " + Math.round(strip.tm.diskActivePct) + "%" + (strip.tm.nvmeTempC > 0 ? (" · " + strip.tm.nvmeTempC + "°C") : "");
        if (id === "network") return "↓" + strip.tm.formatRateShort(strip.tm.netRxBps) + "  ↑" + strip.tm.formatRateShort(strip.tm.netTxBps);
        return strip.tm.gpuCurMhz + " MHz · " + Math.round(strip.tm.gpuVramKb / 1024) + " MB";
    }

    Repeater {
        model: ["cpu", "memory", "disk", "network", "gpu"]

        delegate: Rectangle {
            id: card
            required property string modelData
            readonly property color col: strip.accentFor(card.modelData)
            readonly property bool isFocused: strip.focusedMetric === card.modelData

            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.fillHeight: true
            radius: 10
            color: card.isFocused ? Theme.alpha(card.col, 0.14) : (cardHover.containsMouse ? Theme.islandPillHover : Theme.surfaceCard)
            border.width: 1
            border.color: card.isFocused ? card.col : (cardHover.containsMouse ? Theme.alpha(card.col, 0.27) : Theme.alpha(Theme.textWhite, 0.09))
            clip: true

            Behavior on color { ColorAnimation { duration: 120 } }

            Canvas {
                id: sparkCanvas
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 1
                anchors.rightMargin: 1
                anchors.bottomMargin: 1
                height: 36

                Connections {
                    target: strip.tm
                    function onHistoryTickChanged() {
                        if (strip.visible) sparkCanvas.requestPaint();
                    }
                }
                Connections {
                    target: strip
                    function onVisibleChanged() {
                        if (strip.visible) sparkCanvas.requestPaint();
                    }
                }
                onWidthChanged: if (strip.visible) requestPaint()
                Component.onCompleted: if (strip.visible) requestPaint()
                onPaint: Charts.drawSpark(
                    sparkCanvas,
                    strip.histFor(card.modelData),
                    strip.capFor(card.modelData),
                    Theme.toCanvasRgba(card.col, 0.95),
                    Theme.toCanvasRgba(card.col, 0.16),
                    9
                )
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 9
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 5

                    Rectangle { width: 6; height: 6; radius: 3; color: card.col }

                    Text {
                        text: strip.titleFor(card.modelData)
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }

                    Item { Layout.fillWidth: true }

                    Text {
                        text: strip.rightTagFor(card.modelData)
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }

                    Text {
                        visible: card.isFocused
                        text: "✕"
                        color: card.col
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 3

                    Text {
                        text: strip.valueFor(card.modelData)
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 19
                        font.weight: Font.DemiBold
                    }

                    Text {
                        text: strip.unitFor(card.modelData)
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: (card.modelData === "cpu" || card.modelData === "gpu") ? 11 : 10
                        Layout.alignment: Qt.AlignBaseline
                    }

                    Item { Layout.fillWidth: true }
                }

                Text {
                    Layout.fillWidth: true
                    text: strip.subFor(card.modelData)
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }

                Item { Layout.fillHeight: true }
            }

            MouseArea {
                id: cardHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: strip.metricClicked(card.modelData)
            }
        }
    }
}
