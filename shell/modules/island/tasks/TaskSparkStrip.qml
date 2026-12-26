import QtQuick
import QtQuick.Layouts
import "../../../config"

// 5 equal-width Argus-style live telemetry sparkline cards (NOVA Catppuccin Frosted Glass)
RowLayout {
    id: strip

    required property var tm
    Layout.fillWidth: true
    Layout.fillHeight: false
    Layout.minimumHeight: 82
    Layout.preferredHeight: 82
    Layout.maximumHeight: 82
    spacing: 8

    signal metricClicked(string metricId)

    function drawSpark(canvas, vals, cap, strokeRgba, fillRgba) {
        if (!canvas || canvas.width <= 0 || canvas.height <= 0) return;
        const ctx = canvas.getContext("2d");
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        if (!vals || vals.length < 2) return;
        const w = canvas.width;
        const h = canvas.height;
        const maxV = Math.max(1, Number(cap || 100));
        const maxPts = 36;
        const stepX = w / (maxPts - 1);
        const startX = Math.max(0, w - (vals.length - 1) * stepX);

        ctx.save();
        const r = Math.min(9, w / 2, h);
        ctx.beginPath();
        ctx.moveTo(0, 0);
        ctx.lineTo(w, 0);
        ctx.lineTo(w, h - r);
        ctx.arcTo(w, h, w - r, h, r);
        ctx.lineTo(r, h);
        ctx.arcTo(0, h, 0, h - r, r);
        ctx.closePath();
        ctx.clip();

        ctx.beginPath();
        for (let i = 0; i < vals.length; i++) {
            const x = startX + i * stepX;
            const norm = Math.max(0, Math.min(1, Number(vals[i] || 0) / maxV));
            const y = h - norm * (h - 4) - 2;
            if (i === 0) ctx.moveTo(x, y);
            else ctx.lineTo(x, y);
        }
        ctx.strokeStyle = strokeRgba;
        ctx.lineWidth = 1.6;
        ctx.lineJoin = "round";
        ctx.stroke();

        ctx.lineTo(w, h);
        ctx.lineTo(startX, h);
        ctx.closePath();
        ctx.fillStyle = fillRgba;
        ctx.fill();
        ctx.restore();
    }

    function dynamicCap(vals, minCap) {
        let m = minCap;
        if (vals) {
            for (let i = 0; i < vals.length; i++) {
                const v = Number(vals[i] || 0);
                if (v > m) m = v;
            }
        }
        return m * 1.2;
    }

    // 1. CPU
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        radius: 10
        color: cpuHover.containsMouse ? Theme.islandPillHover : Theme.surfaceCard
        border.width: 1
        border.color: cpuHover.containsMouse ? "#4589b4fa" : "#18ffffff"
        clip: true
        Behavior on color { ColorAnimation { duration: 120 } }

        Canvas {
            id: cpuCanvas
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
                    if (strip.visible) cpuCanvas.requestPaint();
                }
            }
            onWidthChanged: if (strip.visible) requestPaint()
            Component.onCompleted: if (strip.visible) requestPaint()
            onPaint: strip.drawSpark(cpuCanvas, strip.tm.cpuHist, 100, "rgba(137, 180, 250, 0.95)", "rgba(137, 180, 250, 0.16)")
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 9
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 5
                Rectangle { width: 6; height: 6; radius: 3; color: "#89b4fa" }
                Text {
                    text: "CPU"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: "100%"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 3
                Text {
                    text: String(Math.round(strip.tm.cpuPct))
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 19
                    font.weight: Font.DemiBold
                }
                Text {
                    text: "%"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    Layout.alignment: Qt.AlignBaseline
                }
                Item { Layout.fillWidth: true }
            }

            Text {
                Layout.fillWidth: true
                text: strip.tm.cpuGhz.toFixed(2) + " GHz" + (strip.tm.tempC > 0 ? (" · " + strip.tm.tempC + "°C") : "")
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
                elide: Text.ElideRight
            }
            Item { Layout.fillHeight: true }
        }

        MouseArea {
            id: cpuHover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: strip.metricClicked("cpu")
        }
    }

    // 2. Memory
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        radius: 10
        color: ramHover.containsMouse ? Theme.islandPillHover : Theme.surfaceCard
        border.width: 1
        border.color: ramHover.containsMouse ? "#45cba6f7" : "#18ffffff"
        clip: true
        Behavior on color { ColorAnimation { duration: 120 } }

        Canvas {
            id: ramCanvas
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
                    if (strip.visible) ramCanvas.requestPaint();
                }
            }
            onWidthChanged: if (strip.visible) requestPaint()
            Component.onCompleted: if (strip.visible) requestPaint()
            onPaint: strip.drawSpark(ramCanvas, strip.tm.ramHist, 100, "rgba(203, 166, 247, 0.95)", "rgba(203, 166, 247, 0.16)")
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 9
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 5
                Rectangle { width: 6; height: 6; radius: 3; color: "#cba6f7" }
                Text {
                    text: "Memory"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: strip.tm.ramTotalGb > 0 ? (strip.tm.ramTotalGb.toFixed(0) + " GB") : "100%"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 3
                Text {
                    text: strip.tm.ramUsedGb.toFixed(1)
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 19
                    font.weight: Font.DemiBold
                }
                Text {
                    text: "GB"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    Layout.alignment: Qt.AlignBaseline
                }
                Item { Layout.fillWidth: true }
            }

            Text {
                Layout.fillWidth: true
                text: Math.round(strip.tm.ramPct) + "% · Cache " + strip.tm.cachedGb.toFixed(1) + "G"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
                elide: Text.ElideRight
            }
            Item { Layout.fillHeight: true }
        }

        MouseArea {
            id: ramHover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: strip.metricClicked("memory")
        }
    }

    // 3. Disk
    Rectangle {
        id: diskCard
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        radius: 10
        color: diskHover.containsMouse ? Theme.islandPillHover : Theme.surfaceCard
        border.width: 1
        border.color: diskHover.containsMouse ? "#45f9e2af" : "#18ffffff"
        clip: true
        Behavior on color { ColorAnimation { duration: 120 } }

        readonly property real totalMbps: (strip.tm.diskReadBps + strip.tm.diskWriteBps) / 1048576.0
        readonly property real chartCap: strip.dynamicCap(strip.tm.diskHist, 5.0)

        Canvas {
            id: diskCanvas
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
                    if (strip.visible) diskCanvas.requestPaint();
                }
            }
            onWidthChanged: if (strip.visible) requestPaint()
            Component.onCompleted: if (strip.visible) requestPaint()
            onPaint: strip.drawSpark(diskCanvas, strip.tm.diskHist, diskCard.chartCap, "rgba(249, 226, 175, 0.95)", "rgba(249, 226, 175, 0.16)")
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 9
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 5
                Rectangle { width: 6; height: 6; radius: 3; color: "#f9e2af" }
                Text {
                    text: "Disk"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: Math.round(diskCard.chartCap) + " MB/s"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 3
                Text {
                    text: diskCard.totalMbps >= 10
                        ? diskCard.totalMbps.toFixed(0)
                        : diskCard.totalMbps.toFixed(1)
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 19
                    font.weight: Font.DemiBold
                }
                Text {
                    text: "MB/s"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    Layout.alignment: Qt.AlignBaseline
                }
                Item { Layout.fillWidth: true }
            }

            Text {
                Layout.fillWidth: true
                text: "Active " + Math.round(strip.tm.diskActivePct) + "%" + (strip.tm.nvmeTempC > 0 ? (" · " + strip.tm.nvmeTempC + "°C") : "")
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
                elide: Text.ElideRight
            }
            Item { Layout.fillHeight: true }
        }

        MouseArea {
            id: diskHover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: strip.metricClicked("disk")
        }
    }

    // 4. Network
    Rectangle {
        id: netCard
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        radius: 10
        color: netHover.containsMouse ? Theme.islandPillHover : Theme.surfaceCard
        border.width: 1
        border.color: netHover.containsMouse ? "#45a6e3a1" : "#18ffffff"
        clip: true
        Behavior on color { ColorAnimation { duration: 120 } }

        readonly property real totalBps: strip.tm.netRxBps + strip.tm.netTxBps
        readonly property real chartCapKbps: strip.dynamicCap(strip.tm.netHist, 256.0)

        Canvas {
            id: netCanvas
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
                    if (strip.visible) netCanvas.requestPaint();
                }
            }
            onWidthChanged: if (strip.visible) requestPaint()
            Component.onCompleted: if (strip.visible) requestPaint()
            onPaint: strip.drawSpark(netCanvas, strip.tm.netHist, netCard.chartCapKbps, "rgba(166, 227, 161, 0.95)", "rgba(166, 227, 161, 0.16)")
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 9
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 5
                Rectangle { width: 6; height: 6; radius: 3; color: "#a6e3a1" }
                Text {
                    text: "Network"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: strip.tm.formatRateShort(netCard.chartCapKbps * 1024)
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 3
                Text {
                    readonly property real v: netCard.totalBps
                    text: v >= 1048576 ? (v / 1048576).toFixed(1) : (v >= 1024 ? Math.round(v / 1024).toString() : "0")
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 19
                    font.weight: Font.DemiBold
                }
                Text {
                    text: netCard.totalBps >= 1048576 ? "MB/s" : "KB/s"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    Layout.alignment: Qt.AlignBaseline
                }
                Item { Layout.fillWidth: true }
            }

            Text {
                Layout.fillWidth: true
                text: "↓" + strip.tm.formatRateShort(strip.tm.netRxBps) + "  ↑" + strip.tm.formatRateShort(strip.tm.netTxBps)
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
                elide: Text.ElideRight
            }
            Item { Layout.fillHeight: true }
        }

        MouseArea {
            id: netHover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: strip.metricClicked("network")
        }
    }

    // 5. GPU
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        radius: 10
        color: gpuHover.containsMouse ? Theme.islandPillHover : Theme.surfaceCard
        border.width: 1
        border.color: gpuHover.containsMouse ? "#45f5c2e7" : "#18ffffff"
        clip: true
        Behavior on color { ColorAnimation { duration: 120 } }

        Canvas {
            id: gpuCanvas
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
                    if (strip.visible) gpuCanvas.requestPaint();
                }
            }
            onWidthChanged: if (strip.visible) requestPaint()
            Component.onCompleted: if (strip.visible) requestPaint()
            onPaint: strip.drawSpark(gpuCanvas, strip.tm.gpuHist, 100, "rgba(245, 194, 231, 0.95)", "rgba(245, 194, 231, 0.16)")
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 9
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 5
                Rectangle { width: 6; height: 6; radius: 3; color: "#f5c2e7" }
                Text {
                    text: "GPU"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: strip.tm.gpuDriver ? strip.tm.gpuDriver.toUpperCase() : "100%"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 3
                Text {
                    text: String(Math.round(strip.tm.gpuPct))
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 19
                    font.weight: Font.DemiBold
                }
                Text {
                    text: "%"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    Layout.alignment: Qt.AlignBaseline
                }
                Item { Layout.fillWidth: true }
            }

            Text {
                Layout.fillWidth: true
                text: strip.tm.gpuCurMhz + " MHz · " + Math.round(strip.tm.gpuVramKb / 1024) + " MB"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
                elide: Text.ElideRight
            }
            Item { Layout.fillHeight: true }
        }

        MouseArea {
            id: gpuHover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: strip.metricClicked("gpu")
        }
    }
}
