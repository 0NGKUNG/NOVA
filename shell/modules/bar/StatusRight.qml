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
        radius: 6
        color: hovered && clickable ? hoverColor : "transparent"

        Behavior on color {
            ColorAnimation { duration: Theme.animFast }
        }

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
                if (mouse.button === Qt.RightButton) chip.rightClicked();
                else chip.leftClicked();
            }
            onWheel: wheel => chip.scrolled(wheel.angleDelta.y)
        }
    }

    // 1. Keyboard Layout (EN / TH)
    BarChip {
        onLeftClicked: SystemState.switchKeyboardLayout()

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            text: SystemState.keyboardLayout
            color: SystemState.keyboardLayout === "TH" ? Theme.accent : Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: Theme.fontSizeBar
            font.weight: Font.DemiBold
        }
    }

    // 2. Audio Volume
    BarChip {
        id: volChip
        onLeftClicked: IslandState.toggleMode("system")
        onRightClicked: SystemState.toggleMute()
        onScrolled: deltaY => {
            if (deltaY > 0) SystemState.adjustVolume(5);
            else if (deltaY < 0) SystemState.adjustVolume(-5);
        }

        readonly property color volColor: SystemState.audioMuted ? Theme.textMuted : Theme.textPrimary

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            text: SystemState.volumeIcon
            color: volChip.volColor
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon
        }
        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            visible: !SystemState.audioMuted
            text: SystemState.volumePercent + "%"
            color: volChip.volColor
            font.family: Theme.fontUI
            font.pixelSize: Theme.fontSizeBar
            font.weight: Font.Medium
        }
    }

    // 3. Network
    BarChip {
        onLeftClicked: IslandState.toggleMode("system")
        onRightClicked: Quickshell.execDetached(["nm-connection-editor"])

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            text: SystemState.networkIcon
            color: SystemState.networkConnected ? Theme.textPrimary : Theme.red
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon
        }
    }

    // 4. Battery & Power Saver
    BarChip {
        id: batChip
        visible: SystemState.hasBattery
        onLeftClicked: SystemState.togglePowerSaver()

        readonly property color batColor: {
            if (SystemState.batteryCritical) return Theme.red;
            if (SystemState.batteryWarning) return Theme.yellow;
            if (SystemState.batteryCharging || SystemState.batteryFull) return Theme.green;
            return Theme.textPrimary;
        }

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            text: SystemState.batteryIcon
            color: batChip.batColor
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon
        }
        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            text: SystemState.batteryPercent + "%"
            color: batChip.batColor
            font.family: Theme.fontUI
            font.pixelSize: Theme.fontSizeBar
            font.weight: Font.Medium
        }
        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            visible: SystemState.powerSaverActive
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
                radius: 6
                color: trayMouse.containsMouse ? Theme.glassPillHover : "transparent"

                Behavior on color {
                    ColorAnimation { duration: Theme.animFast }
                }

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

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            text: SystemState.notifIcon
            color: {
                if (SystemState.notifDnd) return Theme.textMuted;
                if (SystemState.notifCount > 0) return Theme.accent;
                return Theme.textPrimary;
            }
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon
        }
    }

    // 7. Power Button (calm monochrome until hover)
    BarChip {
        id: powerChip
        hoverColor: Theme.powerHoverBg
        onLeftClicked: IslandState.toggleMode("power")

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            text: "⏻"
            color: powerChip.hovered ? Theme.red : Theme.textSecondary
            font.family: Theme.fontIcon
            font.pixelSize: Theme.fontSizeIcon

            Behavior on color {
                ColorAnimation { duration: Theme.animFast }
            }
        }
    }
}
