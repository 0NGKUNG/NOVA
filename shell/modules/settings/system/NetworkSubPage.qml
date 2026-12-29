import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// System & Hardware -> Network sub-page (lazy-loaded, manages Wi-Fi scanning lifecycle).
ColumnLayout {
    id: sub

    signal toastRequested(string msg, bool isErr)
    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)

    property string wifiPskSsid: ""
    property string wifiPskReason: ""
    property string wifiPskText: ""
    property bool showWifiPsk: false

    Layout.fillWidth: true
    spacing: 24

    Component.onCompleted: {
        NetworkService.wifiPanelOpen = true;
    }

    Component.onDestruction: {
        NetworkService.wifiPanelOpen = false;
        NetworkService.setWifiScanning(false);
    }

    Connections {
        target: NetworkService
        function onWifiNeedsPassword(ssid, reason) {
            sub.wifiPskSsid = String(ssid || "");
            sub.wifiPskReason = String(reason || "Password required");
            sub.wifiPskText = "";
            sub.showWifiPsk = false;
        }
    }

    SettingsGroup {
        title: "Wi-Fi & Ethernet"
        badgeText: NetworkService.isWired
            ? "Ethernet"
            : (NetworkService.wifiSsid.length > 0
                ? NetworkService.wifiSsid
                : (NetworkService.wifiEnabled ? "Disconnected" : "Off"))
        badgeColor: NetworkService.networkConnected ? Theme.green : Theme.textFeedMuted

        headerRight: [
            SettingsButton {
                text: NetworkService.wifiActivelyScanning ? "Scanning…" : "Scan"
                variant: "subtle"
                compact: true
                enabled: NetworkService.wifiEnabled && !NetworkService.wifiActivelyScanning
                onClicked: NetworkService.requestWifiRescan()
            },
            SettingsToggle {
                checked: NetworkService.wifiEnabled
                onToggled: NetworkService.toggleWifi()
            }
        ]

        SettingsRow {
            showDivider: false
            title: NetworkService.isWired ? "Ethernet Connected" : (NetworkService.wifiEnabled ? "Wi-Fi Radio Enabled" : "Wi-Fi Radio Off")
            subtitle: NetworkService.wifiStatusError.length > 0
                ? NetworkService.wifiStatusError
                : (NetworkService.networkConnected
                    ? (NetworkService.isWired ? "Using wired network interface." : ("Connected to " + NetworkService.wifiSsid))
                    : (NetworkService.wifiEnabled ? "Choose a network below to connect." : "Turn Wi-Fi on to scan for nearby networks."))
        }

        // Inline Wi-Fi password prompt drawer
        Rectangle {
            visible: sub.wifiPskSsid.length > 0
            Layout.fillWidth: true
            implicitHeight: pskCol.implicitHeight + 28
            color: Theme.alpha(Theme.textPrimary, 0.03)

            ColumnLayout {
                id: pskCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                anchors.topMargin: 14
                spacing: 10

                Text {
                    text: "Enter password for \"" + sub.wifiPskSsid + "\" (" + sub.wifiPskReason + ")"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        radius: 8
                        color: wifiPskIn.activeFocus
                            ? Theme.alpha(Theme.textPrimary, 0.11)
                            : Theme.alpha(Theme.textPrimary, 0.06)

                        Behavior on color { ColorAnimation { duration: 120 } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 10
                            spacing: 8

                            TextInput {
                                id: wifiPskIn
                                Layout.fillWidth: true
                                color: Theme.textPrimary
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                                echoMode: sub.showWifiPsk ? TextInput.Normal : TextInput.Password
                                selectByMouse: true
                                selectionColor: Theme.selectionBg
                                selectedTextColor: Theme.textPrimary
                                clip: true
                                text: sub.wifiPskText
                                onTextChanged: sub.wifiPskText = text

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: wifiPskIn.text.length === 0
                                    text: "Wi-Fi passphrase…"
                                    color: Theme.textFeedMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }
                            }

                            Text {
                                text: sub.showWifiPsk ? "󰈉" : "󰈈"
                                color: wifiEyeMouse.containsMouse ? Theme.textPrimary : Theme.textSubtle
                                font.family: Theme.fontIcon
                                font.pixelSize: 15

                                MouseArea {
                                    id: wifiEyeMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: sub.showWifiPsk = !sub.showWifiPsk
                                }
                            }
                        }
                    }

                    SettingsButton {
                        text: "Cancel"
                        variant: "ghost"
                        compact: true
                        onClicked: {
                            sub.wifiPskSsid = "";
                            sub.wifiPskText = "";
                        }
                    }

                    SettingsButton {
                        text: "Connect"
                        variant: "primary"
                        compact: true
                        enabled: sub.wifiPskText.length > 0
                        onClicked: {
                            const target = sub.wifiPskSsid;
                            const psk = sub.wifiPskText;
                            sub.wifiPskSsid = "";
                            sub.wifiPskText = "";
                            NetworkService.wifiConnectWithPsk(target, psk);
                        }
                    }
                }
            }
        }

        Rectangle {
            visible: NetworkService.wifiEnabled && NetworkService.wifiNetworks.length === 0
            Layout.fillWidth: true
            implicitHeight: 54
            color: "transparent"

            Text {
                anchors.centerIn: parent
                text: NetworkService.wifiActivelyScanning ? "Scanning for nearby networks…" : "No Wi-Fi networks found yet. Click Scan."
                color: Theme.textFeedMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }
        }

        Repeater {
            model: NetworkService.wifiNetworks

            delegate: SettingsRow {
                id: netRow
                required property var modelData
                readonly property string ssid: String(modelData.name || "")
                readonly property bool isBusy: NetworkService.wifiBusySsid === netRow.ssid
                readonly property int sigPct: NetworkService.wifiSignalPercent(modelData)

                showDivider: true
                interactive: true
                icon: NetworkService.wifiSignalIcon(netRow.modelData)
                iconColor: netRow.modelData.connected ? Theme.green : Theme.textSubtext0
                title: netRow.ssid
                subtitle: netRow.isBusy
                    ? (NetworkService.wifiBusyAction || "Working…")
                    : (NetworkService.wifiSecurityLabel(modelData) + " · " + netRow.sigPct + "%" + (modelData.known ? " · Saved" : ""))

                Row {
                    spacing: 6
                    Layout.alignment: Qt.AlignVCenter

                    Rectangle {
                        visible: !!netRow.modelData.connected
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: wifiConnTxt.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: Theme.alpha(Theme.green, 0.16)

                        Text {
                            id: wifiConnTxt
                            anchors.centerIn: parent
                            text: "Connected"
                            color: Theme.green
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                    }

                    SettingsButton {
                        visible: !!netRow.modelData.connected
                        text: "Disconnect"
                        variant: "subtle"
                        compact: true
                        enabled: !netRow.isBusy
                        onClicked: NetworkService.wifiDisconnectNet(netRow.modelData)
                    }

                    SettingsButton {
                        visible: !netRow.modelData.connected
                        text: netRow.isBusy ? "…" : "Connect"
                        variant: "subtle"
                        compact: true
                        enabled: !netRow.isBusy
                        onClicked: NetworkService.wifiConnect(netRow.modelData)
                    }

                    SettingsButton {
                        visible: !!netRow.modelData.known
                        icon: "󰆴"
                        variant: "danger"
                        compact: true
                        enabled: !netRow.isBusy
                        onClicked: NetworkService.wifiForgetNet(netRow.modelData)
                    }
                }
            }
        }
    }

    SettingsGroup {
        title: "Related Settings"

        SettingsNavRow {
            showDivider: false
            icon: "󰂯"
            title: "Bluetooth"
            subtitle: "Paired accessories, device battery, and discovery scan"
            onClicked: sub.selectSubTab("bluetooth")
        }

        SettingsNavRow {
            icon: "󰨇"
            title: "Diagnostics"
            subtitle: "Memory usage, PipeWire xruns, logs, and restarts"
            onClicked: sub.navigateRequested("diagnostics", "")
        }
    }
}
