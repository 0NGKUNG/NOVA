import QtQuick
import QtQuick.Layouts
import "../../../config"

// Left collapsible "This PC" overview pane (hardware & OS spec table).
Rectangle {
    id: pane

    required property var tm

    Layout.preferredWidth: 201
    Layout.fillHeight: true
    radius: 11
    color: Theme.surfaceCard
    clip: true

    Flickable {
        id: pcFlick
        anchors.fill: parent
        anchors.margins: 10
        contentHeight: pcCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: pcCol
            width: parent.width
            height: Math.max(pcFlick.height, implicitHeight)
            spacing: 0

            function formatDeviceInfo() {
                const raw = String(pane.tm.staticInfo.hostModel || "Linux Workstation").trim();
                const board = pane.tm.staticInfo.boardName ? ("Board " + pane.tm.staticInfo.boardName) : "";
                const inch = Number(pane.tm.staticInfo.displayInch || 0);
                const m = raw.match(/^(.*?)\s+(2-in-1\s+Laptop|Laptop|Notebook|Desktop)\s+(.*)$/i);
                if (m) {
                    const base = m[1].trim();
                    const form = m[2].trim();
                    const sku = m[3].trim();
                    const title = inch > 0 ? (base + " " + Math.round(inch) + "-inch") : base;
                    const sub = [form, sku, board].filter(s => s.length > 0).join(" · ");
                    return { val: title, sub: sub };
                }
                return { val: raw, sub: board || "Workstation" };
            }

            readonly property var devInfo: pcCol.formatDeviceInfo()
            readonly property string inputCap: {
                const t = !!pane.tm.staticInfo.hasTouch;
                const p = !!pane.tm.staticInfo.hasPen;
                if (t && p) return "Touch & Pen";
                if (t) return "Touch";
                if (p) return "Pen";
                return "Standard";
            }
            readonly property string shortCpu: String(pane.tm.staticInfo.cpuModel || "CPU").replace(/^Intel\s+/i, "")
            readonly property string shortGpu: String(pane.tm.staticInfo.gpuModel || "Intel Graphics").replace(/^Intel\s+/i, "")
            readonly property string shortDisk: {
                const m = (pane.tm.staticInfo.disks && pane.tm.staticInfo.disks.length > 0)
                    ? String(pane.tm.staticInfo.disks[0].model) : "NVMe Drive";
                return m.replace(/\s+HFS[0-9A-Z]+$/i, "");
            }

            // Device identity hero
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: 2
                Layout.bottomMargin: 10
                spacing: 4

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    width: 34
                    height: 34
                    radius: 10
                    color: Theme.alpha(Theme.lavender, 0.10)
                    Text {
                        anchors.centerIn: parent
                        text: "󰌢"
                        color: Theme.lavender
                        font.family: Theme.fontIcon
                        font.pixelSize: 17
                    }
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: pcCol.devInfo.val
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: pcCol.devInfo.sub
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.surfaceBorderSubtle }

            // 2-column hardware & OS spec table
            Repeater {
                model: [
                    {
                        key: "System",
                        val: (pane.tm.staticInfo.osName || "Arch Linux")
                            + (pane.tm.staticInfo.arch ? (" · " + pane.tm.staticInfo.arch) : ""),
                        sub: [
                            pane.tm.staticInfo.kernel ? String(pane.tm.staticInfo.kernel) : "",
                            pane.tm.staticInfo.session ? String(pane.tm.staticInfo.session).replace(/\s*\([^)]*\)\s*$/, "") : ""
                        ].filter(s => s.length > 0).join(" · ")
                    },
                    {
                        key: "CPU",
                        val: pcCol.shortCpu,
                        sub: (pane.tm.staticInfo.cpuCores || 0) + "C / " + (pane.tm.staticInfo.cpuThreads || 0) + "T · Up to " + Number(pane.tm.staticInfo.cpuMaxGhz || 0).toFixed(1) + " GHz"
                    },
                    {
                        key: "Memory",
                        val: pane.tm.ramTotalGb.toFixed(1) + " GB RAM",
                        sub: "ZRAM " + (Number(pane.tm.staticInfo.zramTotalKb || 0) / 1048576).toFixed(0) + " GB"
                    },
                    {
                        key: "Graphics",
                        val: pcCol.shortGpu,
                        sub: "Driver: " + (pane.tm.gpuDriver || "drm")
                            + (pane.tm.gpuMaxMhz > 0 ? (" · " + pane.tm.gpuMaxMhz + " MHz") : "")
                    },
                    {
                        key: "Display",
                        val: (pane.tm.staticInfo.displayMode ? String(pane.tm.staticInfo.displayMode).replace("x", "×") : "Display")
                            + (Number(pane.tm.staticInfo.displayHz || 0) > 0 ? (" @ " + pane.tm.staticInfo.displayHz + "Hz") : ""),
                        sub: [
                            Number(pane.tm.staticInfo.displayInch || 0) > 0 ? (Number(pane.tm.staticInfo.displayInch).toFixed(1) + "\"") : "",
                            pcCol.inputCap
                        ].filter(s => s.length > 0).join(" · ")
                    },
                    {
                        key: "Storage",
                        val: Number(pane.tm.staticInfo.rootUsedGb || 0).toFixed(0) + " / " + Number(pane.tm.staticInfo.rootTotalGb || 0).toFixed(0) + " GB · " + (pane.tm.staticInfo.rootFs || "ext4"),
                        sub: pcCol.shortDisk
                    },
                    {
                        key: "Battery",
                        val: (Number(pane.tm.staticInfo.batDesignWh || 0) > 0)
                            ? (Number(pane.tm.staticInfo.batFullWh || 0).toFixed(1) + " / " + Number(pane.tm.staticInfo.batDesignWh || 0).toFixed(1) + " Wh · " + (pane.tm.staticInfo.batHealthPct || 0) + "%")
                            : "AC Power",
                        sub: (pane.tm.staticInfo.batModel || "")
                            + (pane.tm.staticInfo.batTech ? (" · " + pane.tm.staticInfo.batTech) : "")
                    }
                ]

                delegate: ColumnLayout {
                    required property int index
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 0

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.topMargin: 4
                        Layout.bottomMargin: 4
                        spacing: 6

                        Text {
                            Layout.preferredWidth: 46
                            Layout.alignment: Qt.AlignTop
                            Layout.topMargin: 1
                            text: modelData.key
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 1

                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignRight
                                text: modelData.val
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            Text {
                                visible: modelData.sub.length > 0
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignRight
                                text: modelData.sub
                                color: Theme.textSubtext0
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                elide: Text.ElideRight
                            }
                        }
                    }

                    Rectangle {
                        visible: index < 6
                        Layout.fillWidth: true
                        height: 1
                        color: Theme.alpha(Theme.textWhite, 0.055)
                    }
                }
            }
        }
    }
}
