import QtQuick
import QtQuick.Layouts
import "../../../config"

// Master-Detail Performance View: only ONE large live Canvas paints per tick for minimum CPU overhead
RowLayout {
    id: perf

    required property var tm
    property string activeMetric: "cpu" // "cpu" | "memory" | "gpu" | "disk" | "network"

    spacing: 10

    function drawMini(canvas, vals, cap, strokeRgba, fillRgba) {
        if (!canvas || canvas.width <= 0 || canvas.height <= 0) return;
        const ctx = canvas.getContext("2d");
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        if (!vals || vals.length < 2) return;
        const w = canvas.width;
        const h = canvas.height;
        const maxV = Math.max(1, cap);
        const stepX = w / 35.0;
        const ox = Math.max(0, w - (vals.length - 1) * stepX);
        ctx.beginPath();
        for (let i = 0; i < vals.length; i++) {
            const x = ox + i * stepX;
            const norm = Math.max(0, Math.min(1, Number(vals[i] || 0) / maxV));
            const y = h - norm * (h - 2) - 1;
            if (i === 0) ctx.moveTo(x, y);
            else ctx.lineTo(x, y);
        }
        ctx.strokeStyle = strokeRgba;
        ctx.lineWidth = 1.3;
        ctx.stroke();
        ctx.lineTo(w, h);
        ctx.lineTo(ox, h);
        ctx.closePath();
        ctx.fillStyle = fillRgba;
        ctx.fill();
    }

    function drawMainChart(canvas, s1, c1, f1, s2, c2, f2, cap) {
        if (!canvas || canvas.width <= 0 || canvas.height <= 0) return;
        const ctx = canvas.getContext("2d");
        const w = canvas.width;
        const h = canvas.height;
        ctx.clearRect(0, 0, w, h);

        // Clean faint grid
        ctx.strokeStyle = "rgba(255, 255, 255, 0.06)";
        ctx.lineWidth = 1;
        for (let g = 1; g <= 3; g++) {
            const gy = Math.round((h * g) / 4) + 0.5;
            ctx.beginPath(); ctx.moveTo(0, gy); ctx.lineTo(w, gy); ctx.stroke();
        }
        for (let gx = 1; gx <= 5; gx++) {
            const x = Math.round((w * gx) / 6) + 0.5;
            ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, h); ctx.stroke();
        }

        function drawSeries(vals, stroke, fill) {
            if (!vals || vals.length < 2) return;
            const maxV = Math.max(1, cap);
            const stepX = w / 35.0;
            const ox = Math.max(0, w - (vals.length - 1) * stepX);
            ctx.beginPath();
            for (let i = 0; i < vals.length; i++) {
                const x = ox + i * stepX;
                const norm = Math.max(0, Math.min(1, Number(vals[i] || 0) / maxV));
                const y = h - norm * (h - 6) - 3;
                if (i === 0) ctx.moveTo(x, y);
                else ctx.lineTo(x, y);
            }
            ctx.strokeStyle = stroke;
            ctx.lineWidth = 2.0;
            ctx.lineJoin = "round";
            ctx.stroke();
            ctx.lineTo(w, h);
            ctx.lineTo(ox, h);
            ctx.closePath();
            ctx.fillStyle = fill;
            ctx.fill();
        }

        if (s1) drawSeries(s1, c1, f1);
        if (s2) drawSeries(s2, c2, f2);
    }

    function maxOf(arr, fallback) {
        let m = fallback;
        if (arr) {
            for (let i = 0; i < arr.length; i++) {
                const v = Number(arr[i] || 0);
                if (v > m) m = v;
            }
        }
        return m * 1.25;
    }

    readonly property real diskCap: Math.max(5, Math.max(maxOf(tm.diskReadHist, 4), maxOf(tm.diskWriteHist, 4)))
    readonly property real netCap: Math.max(256, Math.max(maxOf(tm.netRxHist, 200), maxOf(tm.netTxHist, 200)))

    // Left selector rail (5 compact metric cards)
    ColumnLayout {
        Layout.preferredWidth: 192
        Layout.fillHeight: true
        spacing: 8

        Repeater {
            model: [
                { id: "cpu",     label: "CPU",     dot: "#89b4fa", rgba: "137,180,250", val: Math.round(perf.tm.cpuPct) + "%", sub: perf.tm.cpuGhz.toFixed(2) + " GHz · " + (perf.tm.tempC > 0 ? perf.tm.tempC + "°C" : "—"), hist: perf.tm.cpuHist, cap: 100 },
                { id: "memory",  label: "Memory",  dot: "#cba6f7", rgba: "203,166,247", val: perf.tm.ramUsedGb.toFixed(1) + " / " + perf.tm.ramTotalGb.toFixed(0) + "G", sub: Math.round(perf.tm.ramPct) + "% · Cache " + perf.tm.cachedGb.toFixed(1) + "G", hist: perf.tm.ramHist, cap: 100 },
                { id: "gpu",     label: "GPU",     dot: "#f5c2e7", rgba: "245,194,231", val: Math.round(perf.tm.gpuPct) + "%", sub: perf.tm.gpuCurMhz + " MHz · " + Math.round(perf.tm.gpuVramKb / 1024) + " MB", hist: perf.tm.gpuHist, cap: 100 },
                { id: "disk",    label: "Disk",    dot: "#f9e2af", rgba: "249,226,175", val: perf.tm.formatRateShort(perf.tm.diskReadBps + perf.tm.diskWriteBps), sub: "Active " + Math.round(perf.tm.diskActivePct) + "% · NVMe", hist: perf.tm.diskHist, cap: perf.diskCap },
                { id: "network", label: "Network", dot: "#a6e3a1", rgba: "166,227,161", val: perf.tm.formatRateShort(perf.tm.netRxBps + perf.tm.netTxBps), sub: (perf.tm.staticInfo.wifiIface || "Wi-Fi") + (perf.tm.wifiSignalPct > 0 ? " · " + perf.tm.wifiSignalPct + "%" : ""), hist: perf.tm.netHist, cap: perf.netCap }
            ]

            delegate: Rectangle {
                id: railCard
                required property var modelData
                readonly property bool active: perf.activeMetric === modelData.id

                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 10
                color: railCard.active ? "#26ffffff" : (railMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard)
                border.width: 1
                border.color: railCard.active ? modelData.dot : "#14ffffff"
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
                        Component.onCompleted: if (perf.visible) requestPaint()
                        onPaint: perf.drawMini(miniC, railCard.modelData.hist, railCard.modelData.cap, "rgba(" + railCard.modelData.rgba + ",0.95)", "rgba(" + railCard.modelData.rgba + ",0.16)")
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: false
                            spacing: 4
                            Rectangle { width: 6; height: 6; radius: 3; color: railCard.modelData.dot }
                            Text { text: railCard.modelData.label; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: railCard.modelData.val
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            text: railCard.modelData.sub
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
                        perf.activeMetric = railCard.modelData.id;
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
        border.color: "#16ffffff"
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
                        text: {
                            if (perf.activeMetric === "cpu") return "CPU";
                            if (perf.activeMetric === "memory") return "Memory";
                            if (perf.activeMetric === "gpu") return "GPU";
                            if (perf.activeMetric === "disk") return "Disk I/O";
                            return "Network";
                        }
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
                    color: {
                        if (perf.activeMetric === "cpu") return "#89b4fa";
                        if (perf.activeMetric === "memory") return "#cba6f7";
                        if (perf.activeMetric === "gpu") return "#f5c2e7";
                        if (perf.activeMetric === "disk") return "#f9e2af";
                        return "#a6e3a1";
                    }
                    font.family: Theme.fontUI
                    font.pixelSize: 22
                    font.weight: Font.DemiBold
                }
            }

            // Big active Canvas chart
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: false
                Layout.minimumHeight: 165
                Layout.preferredHeight: 175
                radius: 9
                color: "#0cffffff"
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
                        if (perf.activeMetric === "cpu") {
                            perf.drawMainChart(mainChart, perf.tm.cpuHist, "rgba(137,180,250,0.95)", "rgba(137,180,250,0.18)", null, "", "", 100);
                        } else if (perf.activeMetric === "memory") {
                            perf.drawMainChart(mainChart, perf.tm.ramHist, "rgba(203,166,247,0.95)", "rgba(203,166,247,0.18)", null, "", "", 100);
                        } else if (perf.activeMetric === "gpu") {
                            perf.drawMainChart(mainChart, perf.tm.gpuHist, "rgba(245,194,231,0.95)", "rgba(245,194,231,0.18)", null, "", "", 100);
                        } else if (perf.activeMetric === "disk") {
                            perf.drawMainChart(mainChart, perf.tm.diskReadHist, "rgba(137,220,235,0.95)", "rgba(137,220,235,0.16)", perf.tm.diskWriteHist, "rgba(249,226,175,0.95)", "rgba(249,226,175,0.16)", perf.diskCap);
                        } else {
                            perf.drawMainChart(mainChart, perf.tm.netRxHist, "rgba(166,227,161,0.95)", "rgba(166,227,161,0.16)", perf.tm.netTxHist, "rgba(137,180,250,0.95)", "rgba(137,180,250,0.14)", perf.netCap);
                        }
                    }
                }
            }

            // Metric-specific lower detail section
            // 1. CPU: 14-thread bar grid + key stats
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
                            color: "#0effffff"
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
                                color: parent.val >= 75 ? "#48f38ba8" : (parent.val >= 40 ? "#40f9e2af" : "#3a89b4fa")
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
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 40; radius: 7; color: "#0effffff"
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }
            }

            // 2. Memory: segmented bar + ZRAM bar + stats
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
                        color: "#14ffffff"
                        clip: true
                        readonly property real tot: Math.max(0.1, perf.tm.ramTotalGb)
                        Row {
                            anchors.fill: parent
                            Rectangle { height: parent.height; width: parent.width * Math.min(1, perf.tm.ramUsedGb / parent.parent.tot); topLeftRadius: 6; bottomLeftRadius: 6; color: "#cba6f7" }
                            Rectangle { height: parent.height; width: parent.width * Math.min(1 - perf.tm.ramUsedGb / parent.parent.tot, perf.tm.cachedGb / parent.parent.tot); color: "#6689b4fa" }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        spacing: 14
                        Text { text: "● In use: " + perf.tm.ramUsedGb.toFixed(1) + " GB"; color: "#cba6f7"; font.family: Theme.fontUI; font.pixelSize: 10 }
                        Text { text: "● Cached: " + perf.tm.cachedGb.toFixed(1) + " GB"; color: "#89b4fa"; font.family: Theme.fontUI; font.pixelSize: 10 }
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
                        color: "#14ffffff"
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: perf.tm.swapTotalGb > 0 ? parent.width * Math.min(1, perf.tm.swapUsedGb / perf.tm.swapTotalGb) : 0
                            radius: 5
                            color: "#89dceb"
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // 3. GPU: clock bar + top 5 GPU/VRAM consumers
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
                        Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 44; radius: 7; color: "#0effffff"
                        ColumnLayout {
                            anchors.centerIn: parent; spacing: 1
                            Text { Layout.alignment: Qt.AlignHCenter; text: "ACTIVE CLOCK"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Text { Layout.alignment: Qt.AlignHCenter; text: perf.tm.gpuCurMhz + " / " + perf.tm.gpuMaxMhz + " MHz"; color: "#f5c2e7"; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 44; radius: 7; color: "#0effffff"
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
                            color: "#0cffffff"
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 8
                                Text { Layout.fillWidth: true; text: modelData.comm + "  (" + modelData.pid + ")"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; elide: Text.ElideRight }
                                Text { text: Number(modelData.gpu || 0).toFixed(1) + "%"; color: "#f5c2e7"; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Text { Layout.preferredWidth: 64; horizontalAlignment: Text.AlignRight; text: Math.round(Number(modelData.vramKb || 0) / 1024) + " MB"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10 }
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // 4. Disk: Read/Write stats + / capacity bar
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
                            { l: "READ", v: perf.tm.formatRateShort(perf.tm.diskReadBps), c: "#89dceb" },
                            { l: "WRITE", v: perf.tm.formatRateShort(perf.tm.diskWriteBps), c: "#f9e2af" },
                            { l: "ACTIVE", v: Math.round(perf.tm.diskActivePct) + "%", c: Theme.textPrimary },
                            { l: "TEMP", v: perf.tm.nvmeTempC > 0 ? (perf.tm.nvmeTempC + "°C") : "—", c: Theme.textPrimary }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 46; radius: 7; color: "#0effffff"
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
                        color: "#14ffffff"
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: parent.width * Math.min(1, Number(perf.tm.staticInfo.rootUsePct || 0) / 100.0)
                            radius: 6
                            color: "#f9e2af"
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // 5. Network: Download/Upload stats + Wi-Fi signal bar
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
                            { l: "DOWNLOAD", v: perf.tm.formatRateShort(perf.tm.netRxBps), c: "#a6e3a1" },
                            { l: "UPLOAD", v: perf.tm.formatRateShort(perf.tm.netTxBps), c: "#89b4fa" },
                            { l: "INTERFACE", v: perf.tm.staticInfo.wifiIface || "—", c: Theme.textPrimary },
                            { l: "SIGNAL", v: perf.tm.wifiSignalPct > 0 ? (perf.tm.wifiSignalPct + "%") : "—", c: "#a6e3a1" }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 46; radius: 7; color: "#0effffff"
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
                        color: "#14ffffff"
                        clip: true
                        Rectangle {
                            height: parent.height
                            width: parent.width * Math.min(1, perf.tm.wifiSignalPct / 100.0)
                            radius: 6
                            color: "#a6e3a1"
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }
        }
    }
}
