import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// System & Hardware -> Bluetooth sub-page (lazy-loaded, manages discovery lifecycle).
ColumnLayout {
    id: sub

    signal toastRequested(string msg, bool isErr)
    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)

    Layout.fillWidth: true
    spacing: 24

    Component.onCompleted: {
        BluetoothService.btPanelOpen = true;
    }

    Component.onDestruction: {
        BluetoothService.btPanelOpen = false;
        BluetoothService.setBtDiscovering(false);
    }

    SettingsGroup {
        title: "Bluetooth Devices"
        badgeText: !BluetoothService.btEnabled
            ? "Off"
            : (BluetoothService.btConnectedCount > 0
                ? (BluetoothService.btConnectedCount + " connected")
                : (BluetoothService.btDiscovering ? "Scanning…" : "On"))
        badgeColor: BluetoothService.btConnectedCount > 0 ? Theme.green : Theme.textFeedMuted

        headerRight: [
            SettingsButton {
                text: BluetoothService.btDiscovering ? "Stop scan" : "Scan"
                variant: "subtle"
                compact: true
                enabled: BluetoothService.btEnabled
                onClicked: {
                    if (BluetoothService.btDiscovering) BluetoothService.setBtDiscovering(false);
                    else BluetoothService.requestBtScan();
                }
            },
            SettingsToggle {
                checked: BluetoothService.btEnabled
                onToggled: BluetoothService.toggleBluetooth()
            }
        ]

        SettingsRow {
            visible: !BluetoothService.btEnabled || BluetoothService.btStatusError.length > 0 || BluetoothService.btDevices.length === 0
            showDivider: false
            title: !BluetoothService.btEnabled
                ? "Bluetooth Radio Off"
                : (BluetoothService.btStatusError.length > 0 ? "Bluetooth Notice" : "No Devices Found")
            subtitle: !BluetoothService.btEnabled
                ? "Turn Bluetooth on to connect paired devices or scan for new ones."
                : (BluetoothService.btStatusError.length > 0
                    ? BluetoothService.btStatusError
                    : (BluetoothService.btDiscovering ? "Searching for nearby discoverable devices…" : "Click Scan to discover nearby Bluetooth devices."))
        }

        Repeater {
            model: BluetoothService.btEnabled ? BluetoothService.btDevices : []

            delegate: SettingsRow {
                id: btRow
                required property var modelData
                required property int index
                readonly property string addr: String(modelData.address || "")
                readonly property string devName: String(modelData.name || modelData.deviceName || btRow.addr || "Device")
                readonly property bool isPaired: !!(modelData.paired || modelData.bonded)
                readonly property bool isBusy: BluetoothService.btBusyAddress === btRow.addr
                readonly property int batPct: BluetoothService.btDeviceBattery(modelData)

                showDivider: btRow.index > 0
                interactive: true
                icon: BluetoothService.btDeviceIcon(btRow.modelData)
                iconColor: btRow.modelData.connected ? Theme.green : Theme.textSubtext0
                title: btRow.devName
                subtitle: {
                    if (btRow.isBusy) return BluetoothService.btBusyAction || "Working…";
                    if (modelData.connected) return "Connected" + (btRow.batPct >= 0 ? (" · Battery " + btRow.batPct + "%") : "");
                    if (btRow.isPaired) return "Paired";
                    return "Available";
                }

                Row {
                    spacing: 6
                    Layout.alignment: Qt.AlignVCenter

                    SettingsButton {
                        visible: !!btRow.modelData.connected
                        text: "Disconnect"
                        variant: "subtle"
                        compact: true
                        enabled: !btRow.isBusy
                        onClicked: BluetoothService.btDisconnect(btRow.modelData)
                    }

                    SettingsButton {
                        visible: !btRow.modelData.connected && btRow.isPaired
                        text: btRow.isBusy ? "…" : "Connect"
                        variant: "subtle"
                        compact: true
                        enabled: !btRow.isBusy
                        onClicked: BluetoothService.btConnect(btRow.modelData)
                    }

                    SettingsButton {
                        visible: !btRow.modelData.connected && !btRow.isPaired
                        text: btRow.isBusy ? "…" : "Pair"
                        variant: "subtle"
                        compact: true
                        enabled: !btRow.isBusy
                        onClicked: BluetoothService.btPairAndConnect(btRow.modelData)
                    }

                    SettingsButton {
                        visible: btRow.isPaired
                        icon: "󰆴"
                        variant: "danger"
                        compact: true
                        enabled: !btRow.isBusy
                        onClicked: BluetoothService.btForget(btRow.modelData)
                    }
                }
            }
        }
    }

    SettingsGroup {
        title: "Related Settings"

        SettingsNavRow {
            showDivider: false
            icon: "󰕾"
            title: "Sound"
            subtitle: "Switch audio output and microphone routing"
            onClicked: sub.selectSubTab("sound")
        }

        SettingsNavRow {
            icon: "󰤨"
            title: "Network"
            subtitle: "Wi-Fi networks, saved connections, and Ethernet status"
            onClicked: sub.selectSubTab("network")
        }
    }
}
