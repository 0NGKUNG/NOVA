import QtQuick
import QtQuick.Layouts
import Quickshell.Bluetooth
import "../../../config"
import "../../../services"

// Lazy-loaded Bluetooth overlay with guarded forget buttons and UPower HID battery badges.
Item {
    id: btOverlay

    signal scanTimeoutRestartRequested()
    signal scanTimeoutStopRequested()

    // Off state
    Column {
        anchors.centerIn: parent
        visible: !BluetoothService.btEnabled
        spacing: 10

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Bluetooth is turned off"
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 12
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            implicitWidth: turnOnBtTxt.implicitWidth + 18
            implicitHeight: 26
            radius: 7
            color: turnOnBtMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill

            Text {
                id: turnOnBtTxt
                anchors.centerIn: parent
                text: "Turn On Bluetooth"
                color: Theme.lavender
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            MouseArea {
                id: turnOnBtMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    btOverlay.scanTimeoutRestartRequested();
                    BluetoothService.toggleBluetooth();
                }
            }
        }
    }

    // Error banner
    Rectangle {
        id: btErrBanner
        readonly property bool shown: BluetoothService.btEnabled && BluetoothService.btStatusError.length > 0
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: btErrBanner.shown ? 22 : 0
        visible: height > 0
        radius: Theme.radiusSm
        color: Theme.dangerTint

        Text {
            anchors.centerIn: parent
            width: parent.width - 12
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: BluetoothService.btStatusError
            color: Theme.red
            font.family: Theme.fontUI
            font.pixelSize: 10
            font.weight: Font.Medium
        }
    }

    // Device ListView
    ListView {
        id: btList
        visible: BluetoothService.btEnabled
        anchors.top: btErrBanner.bottom
        anchors.topMargin: btErrBanner.shown ? 6 : 0
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: Theme.spaceXs
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: BluetoothService.btDevices

        add: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 150; easing.type: Easing.OutQuart }
        }
        remove: Transition {
            NumberAnimation { property: "opacity"; to: 0; duration: 90; easing.type: Easing.OutQuad }
        }

        footer: Item {
            width: btList.width
            height: (BluetoothService.btDiscovering && BluetoothService.btDevices.length > 0) ? 26 : 0
            visible: height > 0

            Text {
                anchors.centerIn: parent
                text: "Scanning for nearby devices…"
                color: Theme.lavender
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.Medium
                opacity: 0.85
            }
        }

        delegate: Rectangle {
            id: btRow
            required property var modelData
            readonly property bool isConnected: !!(btRow.modelData && btRow.modelData.connected)
            readonly property bool isPaired: !!(btRow.modelData && (btRow.modelData.paired || btRow.modelData.bonded))
            readonly property bool isPairing: !!(btRow.modelData && btRow.modelData.pairing)
            readonly property bool isHelperBusy: BluetoothService.btBusyAddress !== "" && BluetoothService.btBusyAddress === String((btRow.modelData && btRow.modelData.address) || "")
            readonly property bool isBusy: btRow.isHelperBusy || btRow.isPairing || (btRow.modelData && (btRow.modelData.state === BluetoothDeviceState.Connecting || btRow.modelData.state === BluetoothDeviceState.Disconnecting))
            readonly property int batPct: BluetoothService.btDeviceBattery(btRow.modelData)

            function triggerBtAction() {
                const d = btRow.modelData;
                if (!d || btRow.isBusy) return;
                if (btRow.isConnected) {
                    BluetoothService.btDisconnect(d);
                } else if (btRow.isPaired) {
                    BluetoothService.btConnect(d);
                } else {
                    btOverlay.scanTimeoutStopRequested();
                    BluetoothService.btPairAndConnect(d);
                }
            }

            width: btList.width
            height: 38
            radius: Theme.radiusMd
            color: btRow.isConnected
                ? (btRowMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                : (btRowMouse.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.textPrimary, 0.07))

            MouseArea {
                id: btRowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: btRow.triggerBtAction()
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 7
                spacing: 8

                Text {
                    Layout.minimumWidth: 16
                    Layout.preferredWidth: 16
                    Layout.maximumWidth: 16
                    horizontalAlignment: Text.AlignHCenter
                    text: BluetoothService.btDeviceIcon(btRow.modelData)
                    color: btRow.isConnected ? Theme.lavender : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 14
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: String((btRow.modelData && (btRow.modelData.name || btRow.modelData.deviceName || btRow.modelData.address)) || "Device")
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: btRow.isConnected ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: {
                            if (btRow.isHelperBusy && BluetoothService.btBusyAction.length > 0) return BluetoothService.btBusyAction;
                            if (btRow.isPairing) return "Pairing…";
                            if (btRow.modelData && btRow.modelData.state === BluetoothDeviceState.Connecting) return "Connecting…";
                            if (btRow.modelData && btRow.modelData.state === BluetoothDeviceState.Disconnecting) return "Disconnecting…";
                            if (btRow.isConnected) return "Connected";
                            if (btRow.isPaired) return "Paired";
                            return "Available";
                        }
                        color: btRow.isConnected ? Theme.green : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }
                }

                Rectangle {
                    visible: btRow.batPct >= 0
                    implicitWidth: btBatTxt.implicitWidth + 8
                    implicitHeight: 19
                    radius: 5
                    color: btRow.batPct <= 20
                        ? Theme.dangerTint
                        : (btRow.batPct <= 40 ? Theme.warnTint : Theme.successTint)

                    Text {
                        id: btBatTxt
                        anchors.centerIn: parent
                        text: BluetoothService.btBatteryIcon(btRow.batPct) + " " + btRow.batPct + "%"
                        color: btRow.batPct <= 20 ? Theme.red : (btRow.batPct <= 40 ? Theme.yellow : Theme.green)
                        font.family: Theme.fontIcon
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                    }
                }

                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 6

                    // Forget slot — explicit enabled guard prevents invisible click-through
                    Rectangle {
                        readonly property bool canForget: btRow.isPaired && !btRow.isBusy
                        opacity: canForget ? 1.0 : 0.0
                        enabled: canForget
                        Layout.minimumWidth: 20
                        Layout.preferredWidth: 20
                        Layout.maximumWidth: 20
                        Layout.minimumHeight: 20
                        Layout.preferredHeight: 20
                        Layout.maximumHeight: 20
                        radius: 5
                        color: btForgetMouse.containsMouse ? Theme.alpha(Theme.red, 0.20) : Theme.alpha(Theme.textPrimary, 0.07)

                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: btForgetMouse.containsMouse ? Theme.red : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Bold
                        }

                        MouseArea {
                            id: btForgetMouse
                            anchors.fill: parent
                            enabled: parent.canForget
                            hoverEnabled: parent.canForget
                            cursorShape: Qt.PointingHandCursor
                            onClicked: BluetoothService.btForget(btRow.modelData)
                        }
                    }

                    Rectangle {
                        Layout.minimumWidth: 64
                        Layout.preferredWidth: 64
                        Layout.maximumWidth: 64
                        implicitHeight: 22
                        radius: Theme.radiusSm
                        color: btRow.isConnected
                            ? (btActMouse.containsMouse ? Theme.dangerTintHover : Theme.dangerTint)
                            : (btRow.isBusy
                                ? Theme.alpha(Theme.textPrimary, 0.11)
                                : (btActMouse.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textPrimary, 0.12)))

                        Text {
                            anchors.centerIn: parent
                            text: {
                                if (btRow.isBusy) return "…";
                                if (btRow.isConnected) return "Disconnect";
                                if (btRow.isPaired) return "Connect";
                                return "Pair";
                            }
                            color: btRow.isConnected ? Theme.red : (btRow.isBusy ? Theme.yellow : Theme.lavender)
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: btActMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: btRow.triggerBtAction()
                        }
                    }
                }
            }
        }
    }

    Text {
        anchors.centerIn: parent
        visible: BluetoothService.btEnabled && BluetoothService.btDevices.length === 0
        text: BluetoothService.btDiscovering ? "Scanning for nearby devices…" : "No devices found — click Scan"
        color: Theme.textMuted
        font.family: Theme.fontUI
        font.pixelSize: 11
    }
}
