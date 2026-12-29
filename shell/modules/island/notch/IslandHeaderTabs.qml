import QtQuick
import "../../../config"
import "../../../services"

// 3-zone minimal header strip inside the expanded NOVA Island:
// Left: static icon-only tabs + single cross-fading active tab label
// Center: reserved for NovaMascot (Step 2)
// Right: compact status icons (mute/mic-muted/low-battery) + live clock
Item {
    id: header

    property var tabMeta: []

    readonly property bool lowBatOn: !Config.enableTopBar
        && PowerDisplayService.hasBattery
        && !PowerDisplayService.batteryCharging
        && PowerDisplayService.batteryPercent <= 25
    readonly property bool micMutedOn: AudioService.micMuted

    // Left: static icon-only tabs
    Row {
        id: leftZone
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.top: parent.top
        anchors.topMargin: 5
        spacing: 2

        Repeater {
            model: header.tabMeta

            delegate: Rectangle {
                id: tabPill
                required property var modelData
                readonly property bool active: IslandState.activeTab === tabPill.modelData.id
                readonly property bool isFocusRunning: tabPill.modelData.id === "focus" && FocusService.focusRunning
                readonly property int badgeCount: {
                    if (tabPill.modelData.id === "agents") return MissionControlService.activeSessionCount;
                    if (tabPill.modelData.id === "system") return NotifService.count + MissionControlService.waitingCount;
                    return 0;
                }

                width: 28
                height: 28
                radius: Theme.radiusMd
                color: tabMouse.containsMouse ? Theme.glassPillHover : "transparent"
                Behavior on color { ColorAnimation { duration: 160; easing.type: Easing.InOutSine } }

                Text {
                    anchors.centerIn: parent
                    text: tabPill.modelData.icon
                    color: tabPill.active
                        ? Theme.textPrimary
                        : (tabPill.isFocusRunning ? Theme.green : (tabMouse.containsMouse ? Theme.textSecondary : Theme.textMuted))
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                    Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.InOutSine } }
                }

                // Compact corner count dot/badge (never shifts icon position)
                Rectangle {
                    visible: tabPill.badgeCount > 0
                    anchors.top: parent.top
                    anchors.topMargin: 3
                    anchors.right: parent.right
                    anchors.rightMargin: 2
                    width: Math.max(12, badgeTxt.implicitWidth + 4)
                    height: 12
                    radius: 6
                    color: (tabPill.modelData.id === "system" && MissionControlService.waitingCount > 0)
                        ? Theme.yellow
                        : Theme.accent

                    Text {
                        id: badgeTxt
                        anchors.centerIn: parent
                        text: String(tabPill.badgeCount)
                        color: Theme.textOnAccent
                        font.family: Theme.fontUI
                        font.pixelSize: 8
                        font.weight: Font.Bold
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

    // Right: status alerts · live clock | wallpaper & settings actions (mirrors leftZone 14px inset & 28×28 pills)
    Row {
        id: rightZone
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.top: parent.top
        anchors.topMargin: 5
        height: 28
        spacing: 8

        // Cluster 1: status alert icons
        Row {
            visible: AudioService.audioMuted || header.micMutedOn || header.lowBatOn
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6

            Text {
                visible: AudioService.audioMuted
                anchors.verticalCenter: parent.verticalCenter
                text: "󰖁"
                color: Theme.yellow
                font.family: Theme.fontIcon
                font.pixelSize: 12
            }

            Text {
                visible: header.micMutedOn
                anchors.verticalCenter: parent.verticalCenter
                text: "󰍭"
                color: Theme.red
                font.family: Theme.fontIcon
                font.pixelSize: 12
            }

            Text {
                visible: header.lowBatOn
                anchors.verticalCenter: parent.verticalCenter
                text: PowerDisplayService.batteryIcon
                color: PowerDisplayService.batteryCritical ? Theme.red : Theme.yellow
                font.family: Theme.fontIcon
                font.pixelSize: 12
            }
        }

        // Cluster 2: live clock
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: DesktopService.timeText
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 12
            font.weight: Font.DemiBold
        }

        // Subtle hairline divider between clock and action buttons
        Rectangle {
            width: 1
            height: 12
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.glassDivider
        }

        // Cluster 3: action buttons (28×28, spacing 2 — exact match to leftZone tabs)
        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            Rectangle {
                width: 28
                height: 28
                radius: Theme.radiusMd
                color: wpMouse.containsMouse ? Theme.glassPillHover : "transparent"
                Behavior on color { ColorAnimation { duration: 140 } }

                Text {
                    anchors.centerIn: parent
                    text: "󰸉"
                    color: wpMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }

                MouseArea {
                    id: wpMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: WallpaperService.openPicker()
                }
            }

            Rectangle {
                width: 28
                height: 28
                radius: Theme.radiusMd
                color: gearMouse.containsMouse ? Theme.glassPillHover : "transparent"
                Behavior on color { ColorAnimation { duration: 140 } }

                Text {
                    anchors.centerIn: parent
                    text: "󰒓"
                    color: gearMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }

                MouseArea {
                    id: gearMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: IslandState.openSettings("api")
                }
            }
        }
    }
}
