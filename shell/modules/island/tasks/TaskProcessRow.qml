import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../../../config"

// One grouped row in TaskProcessesView (section header, app/tray row, child row, or background proc).
Item {
    id: rowItem

    required property var tm
    required property var coordRoot
    required property int colPidW
    required property int colCpuW
    required property int colRamW
    required property int colDiskW
    required property int colNetW
    required property int colGpuW

    required property int index
    required property string rowKey
    required property string rowKind
    required property bool isTray
    required property bool hasKids
    required property string title
    required property string subtitle
    required property string iconSrc
    required property string badge
    required property string anomaly
    required property string winAddr
    required property int pid
    required property string state
    required property int treeCount
    required property real cpu
    required property real rssKb
    required property real diskBps
    required property real netBps
    required property real netRxBps
    required property real netTxBps
    required property real gpu
    required property real vramKb
    required property string comm
    required property int sectionCount

    signal contextMenuRequested(real vx, real vy, string rKey, int pid, string label, string winAddr, string state, bool isTray)

    readonly property string rKind: rowItem.rowKind
    readonly property string rKey: rowItem.rowKey
    readonly property bool isSelected: rowItem.tm.selectedRowKey === rowItem.rKey && rowItem.rKind !== "section"
    readonly property bool isSuspended: rowItem.state === "T" || rowItem.state === "t"
    readonly property bool isAppsSec: rowItem.rKey === "sec:APPS"
    readonly property bool secExpanded: rowItem.isAppsSec ? rowItem.tm.groupAppsOpen : rowItem.tm.groupBgOpen
    readonly property string expandKey: rowItem.rKind === "app"
        ? String(rowItem.pid)
        : (rowItem.rKind === "proc" && rowItem.hasKids ? ("bg:" + rowItem.comm) : "")

    height: rowItem.rKind === "section" ? 28 : (rowItem.rKind === "child" ? 27 : 31)

    Rectangle {
        anchors.fill: parent
        anchors.leftMargin: rowItem.rKind === "section" ? 0 : 4
        anchors.rightMargin: rowItem.rKind === "section" ? 0 : 4
        anchors.topMargin: 1
        anchors.bottomMargin: 1
        radius: rowItem.rKind === "section" ? 0 : 6
        color: {
            if (rowItem.rKind === "section") return Theme.alpha(Theme.textWhite, 0.055);
            if (rowItem.isSelected) return Theme.alpha(Theme.textWhite, 0.16);
            if (rowMouse.containsMouse) return Theme.surfaceBorderSubtle;
            return "transparent";
        }
    }

    // Section header row
    RowLayout {
        visible: rowItem.rKind === "section"
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 0
            Layout.fillHeight: false
            clip: true
            spacing: 6

            Text {
                text: rowItem.secExpanded ? "▾" : "▸"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
            }
            Rectangle {
                width: 3
                height: 12
                radius: 2
                color: rowItem.isAppsSec ? Theme.accent : Theme.pink
            }
            Text {
                text: rowItem.title
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.DemiBold
            }
            Rectangle {
                implicitWidth: secCntTxt.implicitWidth + 10
                implicitHeight: 15
                radius: 8
                color: rowItem.isAppsSec ? Theme.accentTint : Theme.alpha(Theme.pink, 0.15)
                Text {
                    id: secCntTxt
                    anchors.centerIn: parent
                    text: String(rowItem.sectionCount)
                    color: rowItem.isAppsSec ? Theme.accent : Theme.pink
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Bold
                }
            }
            Item { Layout.fillWidth: true }
        }

        Item { Layout.minimumWidth: rowItem.colPidW; Layout.preferredWidth: rowItem.colPidW; Layout.maximumWidth: rowItem.colPidW; height: 1 }

        Text { Layout.minimumWidth: rowItem.colCpuW; Layout.preferredWidth: rowItem.colCpuW; Layout.maximumWidth: rowItem.colCpuW; rightPadding: 5; horizontalAlignment: Text.AlignRight; text: rowItem.tm.formatCpu(rowItem.cpu); color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium; font.features: ({ "tnum": 1 }) }
        Text { Layout.minimumWidth: rowItem.colRamW; Layout.preferredWidth: rowItem.colRamW; Layout.maximumWidth: rowItem.colRamW; rightPadding: 5; horizontalAlignment: Text.AlignRight; text: rowItem.tm.formatRam(rowItem.rssKb); color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium; font.features: ({ "tnum": 1 }) }
        Text { Layout.minimumWidth: rowItem.colDiskW; Layout.preferredWidth: rowItem.colDiskW; Layout.maximumWidth: rowItem.colDiskW; rightPadding: 5; horizontalAlignment: Text.AlignRight; text: rowItem.tm.formatRateOrZero(rowItem.diskBps); color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium; font.features: ({ "tnum": 1 }) }
        Text { Layout.minimumWidth: rowItem.colNetW; Layout.preferredWidth: rowItem.colNetW; Layout.maximumWidth: rowItem.colNetW; rightPadding: 5; horizontalAlignment: Text.AlignRight; text: rowItem.tm.formatRateOrZero(rowItem.netBps); color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium; font.features: ({ "tnum": 1 }) }
        Text { Layout.minimumWidth: rowItem.colGpuW; Layout.preferredWidth: rowItem.colGpuW; Layout.maximumWidth: rowItem.colGpuW; rightPadding: 5; horizontalAlignment: Text.AlignRight; text: rowItem.gpu >= 0.1 ? (rowItem.gpu.toFixed(1) + "%") : "0%"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium; font.features: ({ "tnum": 1 }) }
    }

    // Data row (app / child / proc)
    RowLayout {
        visible: rowItem.rKind !== "section"
        anchors.fill: parent
        anchors.leftMargin: rowItem.rKind === "child" ? 28 : 10
        anchors.rightMargin: 10
        spacing: 4

        Item {
            id: nameCell
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 0
            Layout.fillHeight: true
            clip: true

            TextMetrics {
                id: nameTitleMetrics
                font: nameTitle.font
                text: nameTitle.text
            }

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Rectangle {
                    id: chevBtn
                    visible: (rowItem.rKind === "app" || rowItem.rKind === "proc") && rowItem.hasKids
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16
                    height: 16
                    radius: 4
                    color: chevMouse.containsMouse ? Theme.alpha(Theme.textWhite, 0.16) : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: rowItem.tm.expandedAppPids[rowItem.expandKey] ? "▾" : "▸"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }
                    MouseArea {
                        id: chevMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: rowItem.tm.toggleExpandApp(rowItem.expandKey)
                    }
                }

                Item {
                    id: chevSpacer
                    visible: (rowItem.rKind === "app" || rowItem.rKind === "proc") && !rowItem.hasKids
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16
                    height: 1
                }

                Text {
                    id: childBranch
                    visible: rowItem.rKind === "child"
                    anchors.verticalCenter: parent.verticalCenter
                    text: "└"
                    color: Theme.textDim
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                }

                Item {
                    id: iconWrap
                    anchors.verticalCenter: parent.verticalCenter
                    width: rowItem.rKind === "child" ? 10 : 16
                    height: rowItem.rKind === "child" ? 10 : 16
                    IconImage {
                        visible: rowItem.rKind === "app" && rowItem.iconSrc.length > 0
                        anchors.fill: parent
                        source: rowItem.iconSrc
                        mipmap: true
                    }
                    Text {
                        visible: !(rowItem.rKind === "app" && rowItem.iconSrc.length > 0)
                        anchors.centerIn: parent
                        text: rowItem.rKind === "app" ? "󰣆" : (rowItem.rKind === "child" ? "·" : "󰒋")
                        color: rowItem.rKind === "app" ? Theme.accent : Theme.textMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: rowItem.rKind === "child" ? 12 : 11
                    }
                }

                Text {
                    id: nameTitle
                    anchors.verticalCenter: parent.verticalCenter
                    readonly property real extrasW:
                        (chevBtn.visible ? chevBtn.width + 6 : 0)
                        + (chevSpacer.visible ? chevSpacer.width + 6 : 0)
                        + (childBranch.visible ? childBranch.implicitWidth + 6 : 0)
                        + iconWrap.width + 6
                        + (treePill.visible ? treePill.width + 6 : 0)
                        + (badgePill.visible ? badgePill.width + 6 : 0)
                        + (anomPill.visible ? anomPill.width + 6 : 0)
                        + (susPill.visible ? susPill.width + 6 : 0)
                    readonly property real maxTitleW: Math.max(0, nameCell.width - extrasW)
                    readonly property real naturalW: Math.ceil(Math.max(nameTitleMetrics.advanceWidth, nameTitleMetrics.boundingRect.width)) + 2
                    width: Math.min(naturalW, maxTitleW)
                    text: rowItem.rKind === "app" ? rowItem.title : rowItem.comm
                    color: rowItem.isSuspended ? Theme.textMuted : Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: rowItem.rKind === "child" ? 10 : 11
                    font.weight: rowItem.rKind === "app" ? Font.Medium : Font.Normal
                    elide: Text.ElideRight
                }

                Rectangle {
                    id: treePill
                    visible: (rowItem.rKind === "app" || rowItem.rKind === "proc") && rowItem.treeCount > 1
                    anchors.verticalCenter: parent.verticalCenter
                    width: tcTxt.implicitWidth + 8
                    height: 14
                    radius: 7
                    color: Theme.glassPillHover
                    Text {
                        id: tcTxt
                        anchors.centerIn: parent
                        text: String(rowItem.treeCount)
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 8
                        font.weight: Font.Bold
                    }
                }

                Rectangle {
                    id: badgePill
                    visible: rowItem.rKind === "app" && rowItem.badge.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    width: bdTxt.implicitWidth + 7
                    height: 14
                    radius: 4
                    color: rowItem.isTray ? Theme.warnTint : Theme.accentTint
                    Text {
                        id: bdTxt
                        anchors.centerIn: parent
                        text: rowItem.badge
                        color: rowItem.isTray ? Theme.yellow : Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 8
                        font.weight: Font.DemiBold
                    }
                }

                Rectangle {
                    id: anomPill
                    visible: rowItem.anomaly.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    width: anomTxt.implicitWidth + 8
                    height: 14
                    radius: 4
                    color: rowItem.anomaly === "HOT"
                        ? Theme.alpha(Theme.red, 0.22)
                        : (rowItem.anomaly === "LEAK" ? Theme.alpha(Theme.yellow, 0.22) : Theme.alpha(Theme.peach, 0.22))
                    Text {
                        id: anomTxt
                        anchors.centerIn: parent
                        text: rowItem.anomaly
                        color: rowItem.anomaly === "HOT"
                            ? Theme.red
                            : (rowItem.anomaly === "LEAK" ? Theme.yellow : Theme.peach)
                        font.family: Theme.fontUI
                        font.pixelSize: 8
                        font.weight: Font.Bold
                    }
                }

                Rectangle {
                    id: susPill
                    visible: rowItem.isSuspended
                    anchors.verticalCenter: parent.verticalCenter
                    width: susTxt.implicitWidth + 8
                    height: 14
                    radius: 4
                    color: Theme.alpha(Theme.yellow, 0.16)
                    Text {
                        id: susTxt
                        anchors.centerIn: parent
                        text: "Suspended"
                        color: Theme.yellow
                        font.family: Theme.fontUI
                        font.pixelSize: 8
                        font.weight: Font.DemiBold
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    readonly property real availW: Math.max(0, nameCell.width - (nameTitle.extrasW + nameTitle.width + 6))
                    visible: rowItem.rKind === "app" && rowItem.subtitle.length > 0 && availW >= 18
                    width: availW
                    text: rowItem.subtitle
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }
            }
        }

        // PID
        Text {
            Layout.minimumWidth: rowItem.colPidW
            Layout.preferredWidth: rowItem.colPidW
            Layout.maximumWidth: rowItem.colPidW
            horizontalAlignment: Text.AlignRight
            text: (rowItem.rKind === "proc" && rowItem.hasKids) ? "" : (rowItem.pid > 0 ? String(rowItem.pid) : "")
            color: Theme.textMuted
            font.family: Theme.fontIcon
            font.pixelSize: 10
        }

        // CPU heatmap
        Rectangle {
            Layout.minimumWidth: rowItem.colCpuW
            Layout.preferredWidth: rowItem.colCpuW
            Layout.maximumWidth: rowItem.colCpuW
            Layout.preferredHeight: 22
            radius: 4
            color: rowItem.cpu >= 0 ? rowItem.tm.cpuHeatBg(rowItem.cpu) : "transparent"
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 5
                anchors.verticalCenter: parent.verticalCenter
                text: rowItem.cpu >= 0 ? rowItem.tm.formatCpu(rowItem.cpu) : "—"
                color: rowItem.cpu >= 0 ? rowItem.tm.cpuColor(rowItem.cpu) : Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.features: ({ "tnum": 1 })
                font.weight: rowItem.cpu >= 10 ? Font.DemiBold : Font.Normal
            }
        }

        // Memory heatmap
        Rectangle {
            Layout.minimumWidth: rowItem.colRamW
            Layout.preferredWidth: rowItem.colRamW
            Layout.maximumWidth: rowItem.colRamW
            Layout.preferredHeight: 22
            radius: 4
            color: rowItem.rssKb > 0 ? rowItem.tm.ramHeatBg(rowItem.rssKb) : "transparent"
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 5
                anchors.verticalCenter: parent.verticalCenter
                text: rowItem.rssKb > 0 ? rowItem.tm.formatRam(rowItem.rssKb) : "—"
                color: rowItem.rssKb >= 1048576 ? Theme.textPrimary : (rowItem.rssKb > 0 ? Theme.textSecondary : Theme.textDim)
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.features: ({ "tnum": 1 })
                font.weight: rowItem.rssKb >= 1048576 ? Font.DemiBold : Font.Normal
            }
        }

        // Disk I/O heatmap
        Rectangle {
            Layout.minimumWidth: rowItem.colDiskW
            Layout.preferredWidth: rowItem.colDiskW
            Layout.maximumWidth: rowItem.colDiskW
            Layout.preferredHeight: 22
            radius: 4
            color: rowItem.diskBps > 51200 ? rowItem.tm.diskHeatBg(rowItem.diskBps) : "transparent"
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 5
                anchors.verticalCenter: parent.verticalCenter
                text: rowItem.pid > 0 ? rowItem.tm.formatRateOrZero(rowItem.diskBps) : "—"
                color: rowItem.diskBps >= 524288 ? Theme.yellow : (rowItem.diskBps > 0 ? Theme.textSecondary : Theme.textDim)
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.features: ({ "tnum": 1 })
            }
        }

        // Network heatmap
        Rectangle {
            Layout.minimumWidth: rowItem.colNetW
            Layout.preferredWidth: rowItem.colNetW
            Layout.maximumWidth: rowItem.colNetW
            Layout.preferredHeight: 22
            radius: 4
            color: rowItem.netBps >= 1024 ? rowItem.tm.netHeatBg(rowItem.netBps) : "transparent"
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 5
                anchors.verticalCenter: parent.verticalCenter
                text: rowItem.pid > 0 ? rowItem.tm.formatRateOrZero(rowItem.netBps) : "—"
                color: rowItem.netBps >= 1024 ? Theme.green : Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.features: ({ "tnum": 1 })
                font.weight: rowItem.netBps >= 102400 ? Font.DemiBold : Font.Normal
            }
        }

        // GPU heatmap
        Rectangle {
            Layout.minimumWidth: rowItem.colGpuW
            Layout.preferredWidth: rowItem.colGpuW
            Layout.maximumWidth: rowItem.colGpuW
            Layout.preferredHeight: 22
            radius: 4
            color: rowItem.gpu >= 0.5 ? rowItem.tm.gpuHeatBg(rowItem.gpu) : "transparent"
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 5
                anchors.verticalCenter: parent.verticalCenter
                text: rowItem.gpu >= 0 ? (rowItem.gpu >= 0.1 ? (rowItem.gpu.toFixed(1) + "%") : "0%") : "—"
                color: rowItem.gpu >= 0.1 ? rowItem.tm.gpuColor(rowItem.gpu) : Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.features: ({ "tnum": 1 })
                font.weight: rowItem.gpu >= 5 ? Font.DemiBold : Font.Normal
            }
        }
    }

    MouseArea {
        id: rowMouse
        z: -1
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (rowItem.rKind === "section") {
                if (mouse.button === Qt.LeftButton) {
                    rowItem.tm.toggleGroupSection(rowItem.isAppsSec ? "apps" : "bg");
                }
                return;
            }
            rowItem.tm.selectRow(
                rowItem.rKey, rowItem.rowKind, rowItem.pid,
                rowItem.isTray ? rowItem.title : (rowItem.title || rowItem.comm),
                rowItem.badge, rowItem.winAddr, rowItem.isTray, rowItem.state,
                rowItem.cpu, rowItem.rssKb, rowItem.diskBps, rowItem.netBps,
                rowItem.netRxBps, rowItem.netTxBps, rowItem.gpu, rowItem.vramKb
            );
            if (mouse.button === Qt.RightButton) {
                const pt = rowMouse.mapToItem(rowItem.coordRoot, mouse.x, mouse.y);
                const label = rowItem.isTray ? (rowItem.title || "Tray App") : (rowItem.title || rowItem.comm || ("PID " + rowItem.pid));
                rowItem.contextMenuRequested(pt.x, pt.y, rowItem.rKey, rowItem.pid, label, rowItem.winAddr, rowItem.state, rowItem.isTray);
            }
        }
        onDoubleClicked: mouse => {
            if (mouse.button !== Qt.LeftButton) return;
            if (rowItem.rKind === "app" && !rowItem.isTray) {
                rowItem.tm.focusSelectedWindow(rowItem.rKey);
            } else if (rowItem.rKind === "proc" && rowItem.hasKids) {
                rowItem.tm.toggleExpandApp(rowItem.expandKey);
            }
        }
    }
}
