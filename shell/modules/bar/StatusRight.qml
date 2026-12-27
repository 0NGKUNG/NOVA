import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import "../../config"
import "../../services"

// Right zone: Airy monochrome Catppuccin Mocha status bar (semantic accents on alerts/states)
// EN/TH · Volume · Network · Battery · Tray · Notifications · Power
RowLayout {
    id: root

    required property var barWindow

    spacing: 2

    component BarLabel: Text {
        Layout.alignment: Qt.AlignVCenter
        Layout.fillHeight: true
        verticalAlignment: Text.AlignVCenter
        horizontalAlignment: Text.AlignHCenter
        color: Theme.textPrimary
        font.family: Theme.fontUI
        font.pixelSize: Theme.fontSizeBar
        font.weight: Font.Medium
    }

    component BarChip: Rectangle {
        id: chip
        default property alias content: inner.data
        property bool hovered: chipMouse.containsMouse
        property bool clickable: true
        property color hoverColor: Theme.glassPillHover

        signal leftClicked()
        signal rightClicked()
        signal scrolled(int deltaY)

        Layout.alignment: Qt.AlignVCenter
        implicitHeight: 22
        implicitWidth: Math.max(24, inner.implicitWidth + 12)
        radius: Theme.radiusSm
        color: hovered && clickable ? hoverColor : "transparent"

        Behavior on color { ColorAnimation { duration: Theme.animFast } }

        RowLayout {
            id: inner
            anchors.centerIn: parent
            height: parent.height
            spacing: 5
        }

        MouseArea {
            id: chipMouse
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: chip.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: mouse => {
                if (!chip.clickable) return;
                if (mouse.button === Qt.RightButton) chip.rightClicked();
                else chip.leftClicked();
            }
            onWheel: wheel => {
                if (chip.clickable) chip.scrolled(wheel.angleDelta.y);
            }
        }
    }

    // 1. Keyboard Layout (EN / TH)
    BarChip {
        onLeftClicked: DesktopService.switchKeyboardLayout()

        BarLabel {
            text: DesktopService.keyboardLayout
            color: DesktopService.keyboardLayout === "TH" ? Theme.accent : Theme.textPrimary
            font.weight: Font.DemiBold
        }
    }

    // 2. Audio Volume
    BarChip {
        id: volChip
        onLeftClicked: IslandState.toggleMode("system")
        onRightClicked: AudioService.toggleMute()
        onScrolled: deltaY => {
            if (deltaY > 0) AudioService.adjustVolume(5);
            else if (deltaY < 0) AudioService.adjustVolume(-5);
        }

        readonly property color volColor: AudioService.audioMuted ? Theme.textMuted : Theme.textPrimary

        BarLabel {
            text: AudioService.volumeIcon
            color: volChip.volColor
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon
        }
        BarLabel {
            visible: !AudioService.audioMuted
            text: AudioService.volumePercent + "%"
            color: volChip.volColor
        }
    }

    // 3. Network
    BarChip {
        onLeftClicked: IslandState.toggleMode("system")
        onRightClicked: Quickshell.execDetached(["nm-connection-editor"])

        BarLabel {
            text: NetworkService.networkIcon
            color: NetworkService.networkConnected ? Theme.textPrimary : Theme.red
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon
        }
    }

    // 4. Battery & Power Saver
    BarChip {
        id: batChip
        visible: PowerDisplayService.hasBattery
        onLeftClicked: PowerDisplayService.togglePowerSaver()

        readonly property color batColor: {
            if (PowerDisplayService.batteryCritical) return Theme.red;
            if (PowerDisplayService.batteryWarning) return Theme.yellow;
            if (PowerDisplayService.batteryCharging || PowerDisplayService.batteryFull) return Theme.green;
            return Theme.textPrimary;
        }

        BarLabel {
            text: PowerDisplayService.batteryIcon
            color: batChip.batColor
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon
        }
        BarLabel {
            text: PowerDisplayService.batteryPercent + "%"
            color: batChip.batColor
        }
        BarLabel {
            visible: PowerDisplayService.powerSaverActive
            text: ""
            color: Theme.green
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeSmall
        }
    }

    // 5. System Tray
    RowLayout {
        Layout.alignment: Qt.AlignVCenter
        spacing: 3
        Layout.leftMargin: SystemTray.items.values.length > 0 ? 3 : 0
        Layout.rightMargin: SystemTray.items.values.length > 0 ? 3 : 0

        Repeater {
            model: SystemTray.items

            delegate: Rectangle {
                id: trayBtn
                required property SystemTrayItem modelData

                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 22
                implicitHeight: 22
                radius: Theme.radiusSm
                color: trayMouse.containsMouse ? Theme.glassPillHover : "transparent"

                Behavior on color { ColorAnimation { duration: Theme.animFast } }

                IconImage {
                    anchors.centerIn: parent
                    width: 13
                    height: 13
                    source: trayBtn.modelData.icon
                }

                MouseArea {
                    id: trayMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton || trayBtn.modelData.onlyMenu) {
                            const pos = trayBtn.mapToItem(null, 0, trayBtn.height);
                            trayBtn.modelData.display(root.barWindow, pos.x, pos.y);
                        } else if (mouse.button === Qt.MiddleButton) {
                            trayBtn.modelData.secondaryActivate();
                        } else {
                            trayBtn.modelData.activate();
                        }
                    }
                }
            }
        }
    }

    // 6. Notifications Bell
    BarChip {
        onLeftClicked: IslandState.toggleMode("notifs")
        onRightClicked: NotifService.toggleDnd()

        BarLabel {
            text: NotifService.notifIcon
            color: {
                if (NotifService.dnd) return Theme.textMuted;
                if (NotifService.count > 0) return Theme.accent;
                return Theme.textPrimary;
            }
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon
        }
    }

    // 7. Power Button
    BarChip {
        id: powerChip
        hoverColor: Theme.powerHoverBg
        onLeftClicked: IslandState.toggleMode("power")

        BarLabel {
            text: "⏻"
            color: powerChip.hovered ? Theme.red : Theme.textSecondary
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon
            Behavior on color { ColorAnimation { duration: Theme.animFast } }
        }
    }
}
