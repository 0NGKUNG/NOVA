import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Centered 7-tab top header strip inside the expanded NOVA Island.
Item {
    id: header

    property var tabMeta: []

    Item {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: 10
        width: tabRow.implicitWidth
        height: 28

        Row {
            id: tabRow
            anchors.fill: parent
            spacing: Theme.spaceXs

            Repeater {
                model: header.tabMeta

                delegate: Rectangle {
                    id: tabPill
                    required property var modelData
                    readonly property bool active: IslandState.activeTab === tabPill.modelData.id
                    readonly property bool navFocused: tabPill.active && IslandState.navZone === "main"
                    readonly property int badgeCount: {
                        if (tabPill.modelData.id === "agents") return MissionControlService.activeSessionCount;
                        if (tabPill.modelData.id === "system") return NotifService.count + MissionControlService.waitingCount;
                        return 0;
                    }
                    readonly property string displayLabel: (tabPill.modelData.id === "focus" && FocusService.focusRunning)
                        ? FocusService.focusTimeText
                        : tabPill.modelData.label

                    width: tabInner.implicitWidth + 12
                    height: 28
                    radius: Theme.radiusMd
                    color: tabPill.navFocused
                        ? Theme.alpha(Theme.textPrimary, 0.18)
                        : (tabPill.active
                            ? Theme.islandPill
                            : (tabMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                    Behavior on color { ColorAnimation { duration: 150 } }

                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 2
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 16
                        height: 2
                        radius: 1
                        color: Theme.accent
                        opacity: tabPill.navFocused ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 140 } }
                    }

                    RowLayout {
                        id: tabInner
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            text: tabPill.modelData.icon
                            color: tabPill.active
                                ? Theme.accent
                                : ((tabPill.modelData.id === "focus" && FocusService.focusRunning) ? Theme.green : Theme.textSecondary)
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                            Behavior on color { ColorAnimation { duration: 140 } }
                        }

                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            text: tabPill.displayLabel
                            color: tabPill.active ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: tabPill.active ? Font.DemiBold : Font.Medium
                            Behavior on color { ColorAnimation { duration: 140 } }
                        }

                        Rectangle {
                            visible: tabPill.badgeCount > 0
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: Math.max(15, badgeTxt.implicitWidth + 6)
                            implicitHeight: 15
                            radius: 7.5
                            color: (tabPill.modelData.id === "system" && MissionControlService.waitingCount > 0) ? Theme.yellow : Theme.accent

                            Text {
                                id: badgeTxt
                                anchors.centerIn: parent
                                text: String(tabPill.badgeCount)
                                color: Theme.textOnAccent
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: Font.Bold
                            }
                        }
                    }

                    MouseArea {
                        id: tabMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: IslandState.switchTab(tabPill.modelData.id)
                    }
                }
            }
        }
    }
}
