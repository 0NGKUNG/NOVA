import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Lazy-loaded native Hyprland Display Cast mode switcher.
Item {
    id: displayOverlay

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.spaceXs

        Text {
            Layout.fillWidth: true
            Layout.leftMargin: 2
            text: PowerDisplayService.hasExternalMonitor
                ? ("External: " + PowerDisplayService.externalMonitorName)
                : ("Only laptop screen (" + PowerDisplayService.internalMonitorName + ") detected")
            color: PowerDisplayService.hasExternalMonitor ? Theme.mauve : Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 10
            font.weight: Font.Medium
            elide: Text.ElideRight
        }

        Repeater {
            model: [
                { id: "laptop",   icon: "󰌢", title: "Laptop only",   sub: "Use built-in screen only" },
                { id: "extend",   icon: "󰍺", title: "Extend",        sub: "External display to the right" },
                { id: "mirror",   icon: "󰍹", title: "Mirror",        sub: "Duplicate laptop screen" },
                { id: "external", icon: "󰶐", title: "External only", sub: "Turn off built-in screen" }
            ]

            delegate: Rectangle {
                id: castCard
                required property var modelData
                readonly property bool needsExt: castCard.modelData.id !== "laptop"
                readonly property bool isDisabled: castCard.needsExt && !PowerDisplayService.hasExternalMonitor
                readonly property bool isSelected: PowerDisplayService.displayCastMode === castCard.modelData.id

                Layout.fillWidth: true
                Layout.preferredHeight: 35
                radius: 9
                opacity: castCard.isDisabled ? 0.45 : 1.0
                color: castCard.isSelected
                    ? Theme.alpha(Theme.mauve, 0.18)
                    : (castMouse.containsMouse && !castCard.isDisabled ? Theme.glassPillHover : Theme.alpha(Theme.textPrimary, 0.07))
                border.width: 0

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 10

                    Text {
                        Layout.minimumWidth: 18
                        Layout.preferredWidth: 18
                        Layout.maximumWidth: 18
                        horizontalAlignment: Text.AlignHCenter
                        text: castCard.modelData.icon
                        color: castCard.isSelected ? Theme.mauve : Theme.textSecondary
                        font.family: Theme.fontIcon
                        font.pixelSize: 15
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 0

                        Text {
                            Layout.fillWidth: true
                            text: castCard.modelData.title
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: castCard.isSelected ? Font.Bold : Font.Medium
                        }

                        Text {
                            Layout.fillWidth: true
                            text: castCard.modelData.sub
                            color: castCard.isSelected ? Theme.mauve : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            elide: Text.ElideRight
                        }
                    }

                    Text {
                        visible: castCard.isSelected
                        text: "✓"
                        color: Theme.mauve
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: Font.Bold
                    }
                }

                MouseArea {
                    id: castMouse
                    anchors.fill: parent
                    hoverEnabled: !castCard.isDisabled
                    enabled: !castCard.isDisabled
                    cursorShape: Qt.PointingHandCursor
                    onClicked: PowerDisplayService.setDisplayCastMode(castCard.modelData.id)
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            radius: 9
            color: wpBtnMouse.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.textPrimary, 0.07)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 10

                Text {
                    Layout.minimumWidth: 18
                    Layout.preferredWidth: 18
                    Layout.maximumWidth: 18
                    horizontalAlignment: Text.AlignHCenter
                    text: "󰸉"
                    color: Theme.accent
                    font.family: Theme.fontIcon
                    font.pixelSize: 14
                }

                Text {
                    Layout.fillWidth: true
                    text: "Wallpaper & Palette"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                Text {
                    text: Icons.chevronRight
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 13
                }
            }

            MouseArea {
                id: wpBtnMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: WallpaperService.openPicker()
            }
        }

        Item { Layout.fillHeight: true }
    }
}
