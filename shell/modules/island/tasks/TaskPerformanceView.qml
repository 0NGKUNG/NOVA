import QtQuick
import QtQuick.Layouts
import "../../../config"
import "TaskChartUtils.js" as Charts

// Master-Detail Performance View with a static rail Repeater so mini Canvas FBOs
// are created once and never rebuilt on telemetry ticks.
RowLayout {
    id: perf

    required property var tm
    property string activeMetric: "cpu" // "cpu" | "memory" | "gpu" | "disk" | "network"

    spacing: 10

    readonly property real diskCap: Math.max(5, Math.max(Charts.dynamicCap(tm.diskReadHist, 4, 1.25), Charts.dynamicCap(tm.diskWriteHist, 4, 1.25)))
    readonly property real netCap: Math.max(256, Math.max(Charts.dynamicCap(tm.netRxHist, 200, 1.25), Charts.dynamicCap(tm.netTxHist, 200, 1.25)))

    function metricColor(id) {
        if (id === "cpu") return Theme.accent;
        if (id === "memory") return Theme.mauve;
        if (id === "gpu") return Theme.pink;
        if (id === "disk") return Theme.yellow;
        return Theme.green;
    }

    function metricLabel(id) {
        if (id === "cpu") return "CPU";
        if (id === "memory") return "Memory";
        if (id === "gpu") return "GPU";
        if (id === "disk") return "Disk";
        return "Network";
    }

    function metricHist(id) {
        if (id === "cpu") return perf.tm.cpuHist;
        if (id === "memory") return perf.tm.ramHist;
        if (id === "gpu") return perf.tm.gpuHist;
        if (id === "disk") return perf.tm.diskHist;
        return perf.tm.netHist;
    }

    function metricCap(id) {
        if (id === "disk") return perf.diskCap;
        if (id === "network") return perf.netCap;
        return 100;
    }

    function metricValue(id) {
        if (id === "cpu") return Math.round(perf.tm.cpuPct) + "%";
        if (id === "memory") return perf.tm.ramUsedGb.toFixed(1) + " / " + perf.tm.ramTotalGb.toFixed(0) + "G";
        if (id === "gpu") return Math.round(perf.tm.gpuPct) + "%";
        if (id === "disk") return perf.tm.formatRateShort(perf.tm.diskReadBps + perf.tm.diskWriteBps);
        return perf.tm.formatRateShort(perf.tm.netRxBps + perf.tm.netTxBps);
    }

    function metricSub(id) {
        if (id === "cpu") return perf.tm.cpuGhz.toFixed(2) + " GHz · " + (perf.tm.tempC > 0 ? perf.tm.tempC + "°C" : "—");
        if (id === "memory") return Math.round(perf.tm.ramPct) + "% · Cache " + perf.tm.cachedGb.toFixed(1) + "G";
        if (id === "gpu") return perf.tm.gpuCurMhz + " MHz · " + Math.round(perf.tm.gpuVramKb / 1024) + " MB";
        if (id === "disk") return "Active " + Math.round(perf.tm.diskActivePct) + "% · NVMe";
        return (perf.tm.staticInfo.wifiIface || "Wi-Fi") + (perf.tm.wifiSignalPct > 0 ? " · " + perf.tm.wifiSignalPct + "%" : "");
    }

    onVisibleChanged: if (visible) mainChart.requestPaint()
    onActiveMetricChanged: if (visible) mainChart.requestPaint()

    // Left selector rail (static model keeps all 5 Canvas FBOs alive)
    ColumnLayout {
        Layout.preferredWidth: 192
        Layout.fillHeight: true
        spacing: 8

        Repeater {
            model: ["cpu", "memory", "gpu", "disk", "network"]

            delegate: Rectangle {
                id: railCard
                required property string modelData
                readonly property bool active: perf.activeMetric === railCard.modelData
                readonly property color dotCol: perf.metricColor(railCard.modelData)

                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 10
                color: railCard.active ? Theme.alpha(Theme.textWhite, 0.15) : (railMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard)
                border.width: 1
                border.color: railCard.active ? railCard.dotCol : Theme.surfaceCard
                clip: true

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 9
                    spacing: 8

                    Canvas {
                        id: miniC
                        width: 52
                        height: 36

                        Connections {
                            target: perf.tm
                            function onHistoryTickChanged() {
                                if (perf.visible) miniC.requestPaint();
                            }
                        }
                        Connections {
                            target: perf
                            function onVisibleChanged() {
                                if (perf.visible) miniC.requestPaint();
                            }
                        }
                        Component.onCompleted: if (perf.visible) requestPaint()
                        onPaint: Charts.drawSpark(
                            miniC,
                            perf.metricHist(railCard.modelData),
                            perf.metricCap(railCard.modelData),
                            Theme.toCanvasRgba(railCard.dotCol, 0.95),
                            Theme.toCanvasRgba(railCard.dotCol, 0.16),
                            0
                        )
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: false
                            spacing: 4
                            Rectangle { width: 6; height: 6; radius: 3; color: railCard.dotCol }
                            Text {
                                text: perf.metricLabel(railCard.modelData)
                                color: Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: perf.metricValue(railCard.modelData)
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            Layout.fillWidth: true
                            text: perf.metricSub(railCard.modelData)
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            elide: Text.ElideRight
                        }
                    }
                }

                MouseArea {
                    id: railMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        perf.activeMetric = railCard.modelData;
                        mainChart.requestPaint();
                    }
                }
            }
        }
    }

    // Right detail panel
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
            anchors.margins: 14
            spacing: 10

            // Header
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 8

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Text {
                        text: perf.activeMetric === "disk" ? "Disk I/O" : perf.metricLabel(perf.activeMetric)
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }

                    Text {
                        text: {
                            if (perf.activeMetric === "cpu") return (perf.tm.staticInfo.cpuModel || "CPU") + " · " + (perf.tm.staticInfo.cpuCores || 0) + "C / " + (perf.tm.staticInfo.cpuThreads || 0) + "T";
                            if (perf.activeMetric === "memory") return perf.tm.ramTotalGb.toFixed(1) + " GB RAM · " + (Number(perf.tm.staticInfo.zramTotalKb || 0) / 1048576).toFixed(0) + " GB ZRAM";
                            if (perf.activeMetric === "gpu") return (perf.tm.staticInfo.gpuModel || "Intel Graphics") + " (" + (perf.tm.gpuDriver || "drm") + ")";
                            if (perf.activeMetric === "disk") return (perf.tm.staticInfo.disks && perf.tm.staticInfo.disks.length > 0) ? String(perf.tm.staticInfo.disks[0].model) : "NVMe Storage";
                            return "Interface: " + (perf.tm.staticInfo.wifiIface || "wlo1");
                        }
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }
                }

                Text {
                    text: {
                        if (perf.activeMetric === "cpu") return Math.round(perf.tm.cpuPct) + "%";
                        if (perf.activeMetric === "memory") return Math.round(perf.tm.ramPct) + "%";
                        if (perf.activeMetric === "gpu") return Math.round(perf.tm.gpuPct) + "%";
                        if (perf.activeMetric === "disk") return perf.tm.formatRateShort(perf.tm.diskReadBps + perf.tm.diskWriteBps);
                        return perf.tm.formatRateShort(perf.tm.netRxBps + perf.tm.netTxBps);
                    }
                    color: perf.metricColor(perf.activeMetric)
                    font.family: Theme.fontUI
                    font.pixelSize: 22
                    font.weight: Font.DemiBold
                }
            }

            // Main active Canvas chart
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: false
                Layout.minimumHeight: 165
                Layout.preferredHeight: 175
                radius: 9
                color: Theme.alpha(Theme.textWhite, 0.05)
                clip: true

                Canvas {
                    id: mainChart
                    anchors.fill: parent
                    anchors.margins: 4

                    Connections {
                        target: perf.tm
                        function onHistoryTickChanged() {
                            if (perf.visible) mainChart.requestPaint();
                        }
                    }
                    onWidthChanged: if (perf.visible) requestPaint()
                    onHeightChanged: if (perf.visible) requestPaint()
                    Component.onCompleted: if (perf.visible) requestPaint()

                    onPaint: {
                        const grid = Theme.toCanvasRgba(Theme.textWhite, 0.06);
                        if (perf.activeMetric === "cpu") {
                            Charts.drawMainChart(mainChart, perf.tm.cpuHist, Theme.toCanvasRgba(Theme.accent, 0.95), Theme.toCanvasRgba(Theme.accent, 0.18), null, "", "", 100, grid);
                        } else if (perf.activeMetric === "memory") {
                            Charts.drawMainChart(mainChart, perf.tm.ramHist, Theme.toCanvasRgba(Theme.mauve, 0.95), Theme.toCanvasRgba(Theme.mauve, 0.18), null, "", "", 100, grid);
                        } else if (perf.activeMetric === "gpu") {
                            Charts.drawMainChart(mainChart, perf.tm.gpuHist, Theme.toCanvasRgba(Theme.pink, 0.95), Theme.toCanvasRgba(Theme.pink, 0.18), null, "", "", 100, grid);
                        } else if (perf.activeMetric === "disk") {
                            Charts.drawMainChart(mainChart, perf.tm.diskReadHist, Theme.toCanvasRgba(Theme.cyan, 0.95), Theme.toCanvasRgba(Theme.cyan, 0.16), perf.tm.diskWriteHist, Theme.toCanvasRgba(Theme.yellow, 0.95), Theme.toCanvasRgba(Theme.yellow, 0.16), perf.diskCap, grid);
                        } else {
                            Charts.drawMainChart(mainChart, perf.tm.netRxHist, Theme.toCanvasRgba(Theme.green, 0.95), Theme.toCanvasRgba(Theme.green, 0.16), perf.tm.netTxHist, Theme.toCanvasRgba(Theme.accent, 0.95), Theme.toCanvasRgba(Theme.accent, 0.14), perf.netCap, grid);
                        }
                    }
                }
            }

            // 1. CPU: logical cores grid + key stats
            ColumnLayout {
                visible: perf.activeMetric === "cpu"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 8

                Text { text: "LOGICAL CORES (" + perf.tm.corePcts.length + ")"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Bold }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 7
                    rowSpacing: 6
                    columnSpacing: 6

                    Repeater {
                        model: perf.tm.corePcts
                        delegate: Rectangle {
                            required property int index
                            required property var modelData
                            readonly property int val: Math.max(0, Math.min(100, Number(modelData || 0)))
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            implicitHeight: 52
                            radius: 6
                            color: Theme.alpha(Theme.textWhite, 0.055)
                            clip: true

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: Math.max(2, Math.round((parent.height - 18) * (parent.val / 100.0)))
                                topLeftRadius: 0
                                topRightRadius: 0
                                bottomLeftRadius: 6
                                bottomRightRadius: 6
                                color: parent.val >= 75
                                    ? Theme.alpha(Theme.red, 0.28)
                                    : (parent.val >= 40 ? Theme.alpha(Theme.yellow, 0.25) : Theme.alpha(Theme.accent, 0.23))
                            }
                            Text { anchors.top: parent.top; anchors.topMargin: 3; anchors.left: parent.left; anchors.leftMargin: 5; text: "C" + index; color: Theme.textMuted; font.family: Theme.fontIcon; font.pixelSize: 8 }
                            Text { anchors.bottom: parent.bottom; anchors.bottomMargin: 4; anchors.horizontalCenter: parent.horizontalCenter; text: parent.val + "%"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                        }
                    }
                }

                Item { Layout.fillHeight: true }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 8
                    Repeater {
                        model: [
                            { l: "CLOCK", v: perf.tm.cpuGhz.toFixed(2) + " GHz" },
                            { l: "TEMP", v: perf.tm.tempC > 0 ? (perf.tm.tempC + "°C") : "—" },
                            { l: "THREADS", v: String(perf.tm.threadsTotal) },
                            { l: "PROCESSES", v: String(perf.tm.procsTotal) },
                            { l: "UPTIME", v: perf.tm.formatUptime(perf.tm.uptimeSec) }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 40; radius: 7; color: Theme.alpha(Theme.textWhite, 0.055)
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }
            }

            // 2. Memory: composition bar + ZRAM
            ColumnLayout {
                visible: perf.activeMetric === "memory"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Text { text: "COMPOSITION"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Bold }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 16
                        radius: 6
                        color: Theme.surfaceCard
                        clip: true
                        readonly property real tot: Math.max(0.1, perf.tm.ramTotalGb)
                        Row {
                            anchors.fill: parent
                            Rectangle { height: parent.height; width: parent.width * Math.min(1, perf.tm.ramUsedGb / parent.parent.tot); topLeftRadius: 6; bottomLeftRadius: 6; color: Theme.mauve }
                            Rectangle { height: parent.height; width: parent.width * Math.min(1 - perf.tm.ramUsedGb / parent.parent.tot, perf.tm.cachedGb / parent.parent.tot); color: Theme.alpha(Theme.accent, 0.40) }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        spacing: 14
                        Text { text: "● In use: " + perf.tm.ramUsedGb.toFixed(1) + " GB"; color: Theme.mauve; font.family: Theme.fontUI; font.pixelSize: 10 }
                        Text { text: "● Cached: " + perf.tm.cachedGb.toFixed(1) + " GB"; color: Theme.accent; font.family: Theme.fontUI; font.pixelSize: 10 }
                        Text { text: "● Free: " + Math.max(0, perf.tm.ramTotalGb - perf.tm.ramUsedGb).toFixed(1) + " GB"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 10 }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Text { text: "ZRAM / SWAP (" + perf.tm.swapUsedGb.toFixed(2) + " / " + perf.tm.swapTotalGb.toFixed(1) + " GB)"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Bold }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 10
                        radius: 5
                        color: Theme.surfaceCard
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: perf.tm.swapTotalGb > 0 ? parent.width * Math.min(1, perf.tm.swapUsedGb / perf.tm.swapTotalGb) : 0
                            radius: 5
                            color: Theme.cyan
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // 3. GPU: clock + top consumers
            ColumnLayout {
                visible: perf.activeMetric === "gpu"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 8
                    Rectangle {
                        Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 44; radius: 7; color: Theme.alpha(Theme.textWhite, 0.055)
                        ColumnLayout {
                            anchors.centerIn: parent; spacing: 1
                            Text { Layout.alignment: Qt.AlignHCenter; text: "ACTIVE CLOCK"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Text { Layout.alignment: Qt.AlignHCenter; text: perf.tm.gpuCurMhz + " / " + perf.tm.gpuMaxMhz + " MHz"; color: Theme.pink; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 44; radius: 7; color: Theme.alpha(Theme.textWhite, 0.055)
                        ColumnLayout {
                            anchors.centerIn: parent; spacing: 1
                            Text { Layout.alignment: Qt.AlignHCenter; text: "RESIDENT VRAM"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Text { Layout.alignment: Qt.AlignHCenter; text: (perf.tm.gpuVramKb / 1024).toFixed(0) + " MB"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                        }
                    }
                }

                Text { text: "TOP GPU / VRAM CONSUMERS"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Bold }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3
                    Repeater {
                        model: perf.tm.topGpuProcs
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 24
                            radius: 6
                            color: Theme.alpha(Theme.textWhite, 0.05)
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 8
                                Text { Layout.fillWidth: true; text: modelData.comm + "  (" + modelData.pid + ")"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; elide: Text.ElideRight }
                                Text { text: Number(modelData.gpu || 0).toFixed(1) + "%"; color: Theme.pink; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Text { Layout.preferredWidth: 64; horizontalAlignment: Text.AlignRight; text: Math.round(Number(modelData.vramKb || 0) / 1024) + " MB"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10 }
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // 4. Disk: Read/Write + root capacity bar
            ColumnLayout {
                visible: perf.activeMetric === "disk"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 8
                    Repeater {
                        model: [
                            { l: "READ", v: perf.tm.formatRateShort(perf.tm.diskReadBps), c: Theme.cyan },
                            { l: "WRITE", v: perf.tm.formatRateShort(perf.tm.diskWriteBps), c: Theme.yellow },
                            { l: "ACTIVE", v: Math.round(perf.tm.diskActivePct) + "%", c: Theme.textPrimary },
                            { l: "TEMP", v: perf.tm.nvmeTempC > 0 ? (perf.tm.nvmeTempC + "°C") : "—", c: Theme.textPrimary }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 46; radius: 7; color: Theme.alpha(Theme.textWhite, 0.055)
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: modelData.c; font.family: Theme.fontUI; font.pixelSize: 13; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Text {
                        text: "ROOT (/) · " + Number(perf.tm.staticInfo.rootUsedGb || 0).toFixed(1) + " / " + Number(perf.tm.staticInfo.rootTotalGb || 0).toFixed(1) + " GB (" + (perf.tm.staticInfo.rootUsePct || 0) + "%)"
                        color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Bold
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 12
                        radius: 6
                        color: Theme.surfaceCard
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: parent.width * Math.min(1, Number(perf.tm.staticInfo.rootUsePct || 0) / 100.0)
                            radius: 6
                            color: Theme.yellow
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // 5. Network: Download/Upload + Wi-Fi signal bar
            ColumnLayout {
                visible: perf.activeMetric === "network"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 8
                    Repeater {
                        model: [
                            { l: "DOWNLOAD", v: perf.tm.formatRateShort(perf.tm.netRxBps), c: Theme.green },
                            { l: "UPLOAD", v: perf.tm.formatRateShort(perf.tm.netTxBps), c: Theme.accent },
                            { l: "INTERFACE", v: perf.tm.staticInfo.wifiIface || "—", c: Theme.textPrimary },
                            { l: "SIGNAL", v: perf.tm.wifiSignalPct > 0 ? (perf.tm.wifiSignalPct + "%") : "—", c: Theme.green }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 46; radius: 7; color: Theme.alpha(Theme.textWhite, 0.055)
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: modelData.c; font.family: Theme.fontUI; font.pixelSize: 13; font.weight: Font.DemiBold }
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
                        height: 12
                        radius: 6
                        color: Theme.surfaceCard
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: parent.width * Math.min(1, perf.tm.wifiSignalPct / 100.0)
                            radius: 6
                            color: Theme.green
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }
        }
    }
}
