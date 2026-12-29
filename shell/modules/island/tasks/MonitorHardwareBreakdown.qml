import QtQuick
import QtQuick.Layouts
import "../../../config"

// Bottom-anchored hardware breakdown section for MonitorFocusView (CPU, Memory, GPU, Disk, Network).
ColumnLayout {
    id: breakdown

    required property var tm
    required property string metric

    Layout.fillWidth: true
    Layout.fillHeight: false
    spacing: 0

    // 1. CPU: Single-row vertical core bars + stats bar
    ColumnLayout {
        visible: breakdown.metric === "cpu"
        Layout.fillWidth: true
        Layout.fillHeight: false
        spacing: 8

        Text {
            text: "LOGICAL CORES (" + breakdown.tm.corePcts.length + ")"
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
                model: breakdown.tm.corePcts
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
                    { l: "CLOCK", v: breakdown.tm.cpuGhz.toFixed(2) + " GHz" },
                    { l: "TEMP", v: breakdown.tm.tempC > 0 ? (breakdown.tm.tempC + "°C") : "—" },
                    { l: "THREADS", v: String(breakdown.tm.threadsTotal) },
                    { l: "PROCS", v: String(breakdown.tm.procsTotal) },
                    { l: "UPTIME", v: breakdown.tm.formatUptime(breakdown.tm.uptimeSec) }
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
        visible: breakdown.metric === "memory"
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
                readonly property real tot: Math.max(0.1, breakdown.tm.ramTotalGb)
                Row {
                    anchors.fill: parent
                    Rectangle { height: parent.height; width: parent.width * Math.min(1, breakdown.tm.ramUsedGb / parent.parent.tot); topLeftRadius: 6; bottomLeftRadius: 6; color: Theme.mauve }
                    Rectangle { height: parent.height; width: parent.width * Math.min(1 - breakdown.tm.ramUsedGb / parent.parent.tot, breakdown.tm.cachedGb / parent.parent.tot); color: Theme.alpha(Theme.accent, 0.45) }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 14
                Text { text: "● In use: " + breakdown.tm.ramUsedGb.toFixed(1) + " GB"; color: Theme.mauve; font.family: Theme.fontUI; font.pixelSize: 10 }
                Text { text: "● Cached: " + breakdown.tm.cachedGb.toFixed(1) + " GB"; color: Theme.accent; font.family: Theme.fontUI; font.pixelSize: 10 }
                Text { text: "● Free: " + Math.max(0, breakdown.tm.ramTotalGb - breakdown.tm.ramUsedGb).toFixed(1) + " GB"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 10 }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 5
            Text { text: "ZRAM / SWAP · " + breakdown.tm.swapUsedGb.toFixed(2) + " / " + breakdown.tm.swapTotalGb.toFixed(1) + " GB"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
            Rectangle {
                Layout.fillWidth: true
                height: 10
                radius: 5
                color: Theme.alpha(Theme.textWhite, 0.06)
                clip: true
                Rectangle {
                    height: parent.height
                    width: breakdown.tm.swapTotalGb > 0 ? parent.width * Math.min(1, breakdown.tm.swapUsedGb / breakdown.tm.swapTotalGb) : 0
                    radius: 5
                    color: Theme.cyan
                }
            }
        }
    }

    // 3. GPU: Slim Clock/VRAM/Driver pills + 4 Engine bars
    ColumnLayout {
        visible: breakdown.metric === "gpu"
        Layout.fillWidth: true
        Layout.fillHeight: false
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: [
                    { l: "ACTIVE CLOCK", v: breakdown.tm.gpuCurMhz + " / " + breakdown.tm.gpuMaxMhz + " MHz", c: Theme.pink },
                    { l: "RESIDENT VRAM", v: (breakdown.tm.gpuVramKb / 1024).toFixed(0) + " MB", c: Theme.textPrimary },
                    { l: "DRIVER", v: (breakdown.tm.gpuDriver || "drm").toUpperCase(), c: Theme.textSecondary }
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
                        const e = breakdown.tm.gpuEngines || ({});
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
        visible: breakdown.metric === "disk"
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
                    text: Number(breakdown.tm.staticInfo.rootUsedGb || 0).toFixed(1) + " / " + Number(breakdown.tm.staticInfo.rootTotalGb || 0).toFixed(1) + " GB (" + (breakdown.tm.staticInfo.rootUsePct || 0) + "%)"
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
                    width: parent.width * Math.min(1, Number(breakdown.tm.staticInfo.rootUsePct || 0) / 100.0)
                    radius: 5
                    color: Theme.yellow
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 5
            visible: !!(breakdown.tm.nvmeSmart && breakdown.tm.nvmeSmart.ok)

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
                    readonly property string st: String((breakdown.tm.nvmeSmart && breakdown.tm.nvmeSmart.selftestStatus) || "")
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
                        const s = breakdown.tm.nvmeSmart || ({});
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
        visible: breakdown.metric === "network"
        Layout.fillWidth: true
        Layout.fillHeight: false
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Repeater {
                model: [
                    { l: "DOWNLOAD", v: breakdown.tm.formatRateShort(breakdown.tm.netRxBps), c: Theme.green },
                    { l: "UPLOAD", v: breakdown.tm.formatRateShort(breakdown.tm.netTxBps), c: Theme.accent }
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
                Text { text: "WI-FI SIGNAL · " + (breakdown.tm.staticInfo.wifiIface || "—"); color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                Item { Layout.fillWidth: true }
                Text { text: breakdown.tm.wifiSignalPct > 0 ? (breakdown.tm.wifiSignalPct + "%") : "—"; color: Theme.green; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
            }
            Rectangle {
                Layout.fillWidth: true
                height: 10
                radius: 5
                color: Theme.alpha(Theme.textWhite, 0.06)
                clip: true
                Rectangle {
                    height: parent.height
                    width: parent.width * Math.min(1, breakdown.tm.wifiSignalPct / 100.0)
                    radius: 5
                    color: Theme.green
                }
            }
        }
    }
}
