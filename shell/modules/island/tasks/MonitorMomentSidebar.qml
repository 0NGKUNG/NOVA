import QtQuick
import QtQuick.Layouts
import "../../../config"

// Right sidebar for MonitorFocusView: live/follow-moment top consumers + Peak/Prev/Next/Live + spike cards.
Rectangle {
    id: sidebar

    required property var tm
    required property string metric
    required property color accentCol
    required property bool isPinned
    required property bool isInspecting
    required property int pinnedIdx
    required property var activeMeta
    required property string activeRange
    required property var snapInfo
    required property var consumersList
    required property var recentSpikes

    signal jumpToPeakRequested()
    signal stepPinRequested(int delta)
    signal clearPinRequested()
    signal pinIndexRequested(int idx)
    signal filterProcessRequested(string procName)

    Layout.preferredWidth: 328
    Layout.minimumWidth: 310
    Layout.maximumWidth: 344
    Layout.fillHeight: true
    radius: 11
    color: Theme.surfaceCard
    clip: true

    function formatStatVal(val) {
        const v = Number(val || 0);
        if (sidebar.metric === "cpu" || sidebar.metric === "memory" || sidebar.metric === "gpu") return Math.round(v) + "%";
        if (sidebar.metric === "disk") return sidebar.tm.formatRateShort(v * 1048576);
        return sidebar.tm.formatRateShort(v * 1024);
    }

    function formatEntryValue(entry) {
        if (!entry) return "—";
        if (sidebar.metric === "cpu") return Math.round(Number(entry.cpu || 0)) + "%";
        if (sidebar.metric === "memory") return Number(entry.ramGb || 0).toFixed(1) + " GB · " + Math.round(Number(entry.ram || 0)) + "%";
        if (sidebar.metric === "gpu") return Math.round(Number(entry.gpu || 0)) + "%";
        if (sidebar.metric === "disk") {
            return "R " + sidebar.tm.formatRateShort(Number(entry.diskReadMb || 0) * 1048576)
                + " · W " + sidebar.tm.formatRateShort(Number(entry.diskWriteMb || 0) * 1048576);
        }
        return "↓ " + sidebar.tm.formatRateShort(Number(entry.netRxKb || 0) * 1024)
            + " · ↑ " + sidebar.tm.formatRateShort(Number(entry.netTxKb || 0) * 1024);
    }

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
                    color: sidebar.isPinned ? sidebar.accentCol : (sidebar.isInspecting ? Theme.textPrimary : Theme.green)
                }

                Text {
                    Layout.fillWidth: true
                    text: sidebar.isPinned
                        ? ("FOLLOWING " + ((sidebar.snapInfo.entry && sidebar.snapInfo.entry.timeLabel) || "—"))
                        : (sidebar.isInspecting
                            ? ("AT " + ((sidebar.snapInfo.entry && sidebar.snapInfo.entry.timeLabel) || "—"))
                            : "LIVE TOP CONSUMERS")
                    color: sidebar.isPinned ? sidebar.accentCol : Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    elide: Text.ElideRight
                }

                // Jump to Peak pill when live
                Rectangle {
                    visible: !sidebar.isPinned && sidebar.activeMeta.length > 0
                    implicitWidth: pkRow.implicitWidth + 12
                    implicitHeight: 19
                    radius: 5
                    color: pkM.containsMouse ? Theme.alpha(sidebar.accentCol, 0.24) : Theme.alpha(Theme.textWhite, 0.06)
                    Row {
                        id: pkRow
                        anchors.centerIn: parent
                        spacing: 4
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 5
                            height: 5
                            radius: 3
                            color: sidebar.accentCol
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Peak"
                            color: sidebar.accentCol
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
                        onClicked: sidebar.jumpToPeakRequested()
                    }
                }

                // Prev / Next / Live controls when following a moment
                Row {
                    visible: sidebar.isPinned
                    spacing: 3

                    Rectangle {
                        width: 19
                        height: 19
                        radius: 5
                        opacity: sidebar.pinnedIdx > 0 ? 1.0 : 0.35
                        color: prevM.containsMouse && sidebar.pinnedIdx > 0 ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.06)
                        Text { anchors.centerIn: parent; text: "◀"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 7 }
                        MouseArea {
                            id: prevM
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: sidebar.pinnedIdx > 0
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sidebar.stepPinRequested(-1)
                        }
                    }

                    Rectangle {
                        width: 19
                        height: 19
                        radius: 5
                        opacity: sidebar.pinnedIdx < (sidebar.activeMeta.length - 1) ? 1.0 : 0.35
                        color: nextM.containsMouse && sidebar.pinnedIdx < (sidebar.activeMeta.length - 1) ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.06)
                        Text { anchors.centerIn: parent; text: "▶"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 7 }
                        MouseArea {
                            id: nextM
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: sidebar.pinnedIdx < (sidebar.activeMeta.length - 1)
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sidebar.stepPinRequested(1)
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
                            onClicked: sidebar.clearPinRequested()
                        }
                    }
                }
            }

            Text {
                text: {
                    if (!sidebar.isInspecting) return "Click any process to filter in Processes";
                    const valTxt = sidebar.formatEntryValue(sidebar.snapInfo.entry);
                    if (!sidebar.snapInfo.snapEntry) return valTxt + " · No snapshot captured";
                    if (sidebar.snapInfo.exact) return valTxt + " · Exact snapshot";
                    const stepSec = sidebar.activeRange === "24h" ? 600 : (sidebar.activeRange === "1h" ? 30 : (sidebar.activeRange === "15m" ? 10 : 3));
                    const approxSec = sidebar.snapInfo.offset * stepSec;
                    const distTxt = approxSec >= 60 ? (Math.round(approxSec / 60) + "m") : (approxSec + "s");
                    return valTxt + " · Nearest (~" + distTxt + " away)";
                }
                color: !sidebar.isInspecting
                    ? Theme.textMuted
                    : (sidebar.snapInfo.exact ? Theme.green : (sidebar.snapInfo.snapEntry ? Theme.yellow : Theme.textMuted))
                font.family: Theme.fontUI
                font.pixelSize: 9
            }
        }

        // Scrollable Consumers ListView
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            Text {
                visible: sidebar.consumersList.length === 0
                anchors.centerIn: parent
                text: sidebar.isInspecting ? "No heavy consumers recorded" : "No active consumers"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            ListView {
                anchors.fill: parent
                visible: sidebar.consumersList.length > 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                spacing: 4
                model: sidebar.consumersList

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
                        color: Theme.alpha(sidebar.accentCol, 0.14)
                    }
                    Rectangle {
                        visible: procItem.barPct > 0
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        width: 2
                        color: sidebar.accentCol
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
                            color: sidebar.accentCol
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
                            if (name.length > 0) sidebar.filterProcessRequested(name);
                        }
                    }
                }
            }
        }

        // Conditional Recent Spikes Picker (equal-width borderless cards, zero emoji)
        ColumnLayout {
            visible: sidebar.recentSpikes.length > 0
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
                    model: sidebar.recentSpikes
                    delegate: Rectangle {
                        id: spikeCard
                        required property var modelData
                        readonly property bool active: sidebar.pinnedIdx === modelData.index

                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        implicitHeight: 38
                        radius: 7
                        color: spikeCard.active
                            ? Theme.alpha(sidebar.accentCol, 0.20)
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
                            color: sidebar.accentCol
                        }

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 1

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: sidebar.formatStatVal(spikeCard.modelData.value)
                                color: spikeCard.active ? sidebar.accentCol : Theme.textPrimary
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
                            onClicked: sidebar.pinIndexRequested(spikeCard.modelData.index)
                        }
                    }
                }
            }
        }
    }
}
