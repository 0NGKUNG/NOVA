import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Lazy-loaded Wi-Fi overlay with inline password bar and guarded forget buttons.
Item {
    id: wifiOverlay

    property var pendingWifiNet: null
    property string localError: ""
    property bool showPassword: false

    readonly property bool hasPasswordPrompt: pendingWifiNet !== null
    readonly property bool passwordInputFocused: wifiPwdInput.activeFocus

    Timer {
        id: errTimer
        interval: 4500
        repeat: false
        onTriggered: wifiOverlay.localError = ""
    }

    Timer {
        id: pwdFocusTimer
        interval: 90
        repeat: false
        onTriggered: {
            if (wifiOverlay.pendingWifiNet !== null) {
                wifiPwdInput.forceActiveFocus();
            }
        }
    }

    Connections {
        target: NetworkService
        function onWifiNeedsPassword(ssid, reason) {
            const targetSsid = String(ssid || "").trim();
            if (!targetSsid) return;
            const nets = NetworkService.wifiNetworks;
            let matched = null;
            for (let i = 0; i < nets.length; i++) {
                if (nets[i] && String(nets[i].name || "") === targetSsid) {
                    matched = nets[i];
                    break;
                }
            }
            wifiOverlay.pendingWifiNet = matched || { name: targetSsid };
            wifiOverlay.showPassword = false;
            wifiOverlay.localError = reason || "Password required";
            errTimer.restart();
            IslandState.navZone = "content";
            pwdFocusTimer.restart();
        }
    }

    function submitPassword() {
        if (!wifiOverlay.pendingWifiNet) return;
        const ssid = String(wifiOverlay.pendingWifiNet.name || "").trim();
        const pwd = wifiPwdInput.text;
        if (!pwd || pwd.length === 0) {
            wifiOverlay.localError = "Enter a password";
            errTimer.restart();
            return;
        }
        wifiOverlay.pendingWifiNet = null;
        wifiOverlay.localError = "";
        wifiOverlay.showPassword = false;
        wifiPwdInput.text = "";
        if (IslandState.navZone === "content") IslandState.navZone = "main";
        NetworkService.wifiConnectWithPsk(ssid, pwd);
    }

    function cancelPassword() {
        pwdFocusTimer.stop();
        wifiOverlay.pendingWifiNet = null;
        wifiOverlay.showPassword = false;
        wifiPwdInput.text = "";
        if (IslandState.navZone === "content") IslandState.navZone = "main";
    }

    function activateNetwork(net) {
        if (!net) return;
        wifiOverlay.localError = "";
        if (net.connected) {
            NetworkService.wifiDisconnectNet(net);
            return;
        }
        if (net.known || !NetworkService.wifiIsSecured(net)) {
            NetworkService.wifiConnect(net);
        } else {
            wifiOverlay.pendingWifiNet = net;
            wifiOverlay.showPassword = false;
            wifiPwdInput.text = "";
            IslandState.navZone = "content";
            pwdFocusTimer.restart();
        }
    }

    Component.onDestruction: {
        pwdFocusTimer.stop();
        errTimer.stop();
    }

    // Off state
    Column {
        anchors.centerIn: parent
        visible: !NetworkService.wifiEnabled
        spacing: 10

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Wi-Fi is turned off"
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 12
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            implicitWidth: turnOnWifiTxt.implicitWidth + 18
            implicitHeight: 26
            radius: 7
            color: turnOnWifiMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill

            Text {
                id: turnOnWifiTxt
                anchors.centerIn: parent
                text: "Turn On Wi-Fi"
                color: Theme.accent
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            MouseArea {
                id: turnOnWifiMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: NetworkService.toggleWifi()
            }
        }
    }

    // Error banner
    Rectangle {
        id: wifiErrBanner
        readonly property string errorText: wifiOverlay.localError.length > 0 ? wifiOverlay.localError : NetworkService.wifiStatusError
        readonly property bool shown: NetworkService.wifiEnabled && errorText.length > 0
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: wifiErrBanner.shown ? 22 : 0
        visible: height > 0
        radius: Theme.radiusSm
        color: Theme.dangerTint

        Text {
            anchors.centerIn: parent
            width: parent.width - 12
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: wifiErrBanner.errorText
            color: Theme.red
            font.family: Theme.fontUI
            font.pixelSize: 10
            font.weight: Font.Medium
        }
    }

    // Inline password prompt
    Rectangle {
        id: wifiPwdBar
        readonly property bool shown: NetworkService.wifiEnabled && wifiOverlay.pendingWifiNet !== null
        anchors.top: wifiErrBanner.bottom
        anchors.topMargin: wifiErrBanner.shown ? 6 : 0
        anchors.left: parent.left
        anchors.right: parent.right
        height: wifiPwdBar.shown ? 58 : 0
        opacity: wifiPwdBar.shown ? 1.0 : 0.0
        visible: height > 1
        clip: true
        radius: Theme.radiusMd
        color: Theme.alpha(Theme.textOnAccent, 0.14)

        Behavior on height {
            NumberAnimation {
                duration: 210
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
            }
        }
        Behavior on opacity {
            NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 7
            spacing: 4

            Text {
                Layout.fillWidth: true
                text: wifiOverlay.pendingWifiNet ? ("Password for " + wifiOverlay.pendingWifiNet.name) : ""
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.Medium
                elide: Text.ElideRight
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                Layout.minimumHeight: 26
                Layout.preferredHeight: 26
                Layout.maximumHeight: 26
                spacing: 6

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 26
                    radius: Theme.radiusSm
                    color: Theme.surfaceRecessed

                    TextInput {
                        id: wifiPwdInput
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 26
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        echoMode: wifiOverlay.showPassword ? TextInput.Normal : TextInput.Password
                        selectByMouse: true
                        clip: true
                        onActiveFocusChanged: {
                            if (activeFocus) IslandState.navZone = "content";
                        }
                        onAccepted: wifiOverlay.submitPassword()
                        Keys.onEscapePressed: event => {
                            wifiOverlay.cancelPassword();
                            event.accepted = true;
                        }
                    }

                    Text {
                        visible: wifiPwdInput.text.length === 0
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        text: "Enter password…"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    Rectangle {
                        anchors.right: parent.right
                        anchors.rightMargin: 3
                        anchors.verticalCenter: parent.verticalCenter
                        width: 20
                        height: 20
                        radius: Theme.radiusXs
                        color: eyePwdMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.12) : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: wifiOverlay.showPassword ? "󰈉" : "󰈈"
                            color: Theme.textMuted
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }

                        MouseArea {
                            id: eyePwdMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: wifiOverlay.showPassword = !wifiOverlay.showPassword
                        }
                    }
                }

                Rectangle {
                    implicitWidth: joinTxt.implicitWidth + 12
                    Layout.preferredHeight: 26
                    radius: Theme.radiusSm
                    color: joinMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill

                    Text {
                        id: joinTxt
                        anchors.centerIn: parent
                        text: "Join"
                        color: Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: joinMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: wifiOverlay.submitPassword()
                    }
                }

                Rectangle {
                    implicitWidth: cancelPwdTxt.implicitWidth + 10
                    Layout.preferredHeight: 26
                    radius: Theme.radiusSm
                    color: cancelPwdMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.16) : "transparent"

                    Text {
                        id: cancelPwdTxt
                        anchors.centerIn: parent
                        text: "×"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                    }

                    MouseArea {
                        id: cancelPwdMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: wifiOverlay.cancelPassword()
                    }
                }
            }
        }
    }

    // Networks ListView
    ListView {
        id: wifiList
        visible: NetworkService.wifiEnabled
        anchors.top: wifiPwdBar.bottom
        anchors.topMargin: (wifiPwdBar.height > 1 || wifiErrBanner.shown) ? 6 : 0
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: Theme.spaceXs
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: NetworkService.wifiNetworks

        add: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 150; easing.type: Easing.OutQuart }
        }
        remove: Transition {
            NumberAnimation { property: "opacity"; to: 0; duration: 90; easing.type: Easing.OutQuad }
        }

        delegate: Rectangle {
            id: wifiRow
            required property var modelData
            readonly property bool isConnected: !!(wifiRow.modelData && wifiRow.modelData.connected)
            readonly property bool isHelperBusy: NetworkService.wifiBusySsid !== "" && NetworkService.wifiBusySsid === String((wifiRow.modelData && wifiRow.modelData.name) || "")
            readonly property bool isChanging: !!(wifiRow.modelData && wifiRow.modelData.stateChanging) || wifiRow.isHelperBusy
            readonly property bool isKnown: !!(wifiRow.modelData && wifiRow.modelData.known)
            readonly property bool isSecured: NetworkService.wifiIsSecured(wifiRow.modelData)
            readonly property int sigPct: NetworkService.wifiSignalPercent(wifiRow.modelData)

            width: wifiList.width
            height: 38
            radius: Theme.radiusMd
            color: wifiRow.isConnected
                ? (wifiRowMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                : (wifiRowMouse.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.textPrimary, 0.07))

            MouseArea {
                id: wifiRowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: wifiOverlay.activateNetwork(wifiRow.modelData)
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
                    text: NetworkService.wifiSignalIcon(wifiRow.modelData)
                    color: wifiRow.isConnected ? Theme.accent : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: String((wifiRow.modelData && wifiRow.modelData.name) || "Network")
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: wifiRow.isConnected ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: {
                            if (wifiRow.isHelperBusy && NetworkService.wifiBusyAction.length > 0) return NetworkService.wifiBusyAction;
                            if (wifiRow.isChanging) return wifiRow.isConnected ? "Disconnecting…" : "Connecting…";
                            if (wifiRow.isConnected) return "Connected · " + wifiRow.sigPct + "%";
                            const parts = [];
                            if (wifiRow.isKnown) parts.push("Saved");
                            parts.push(NetworkService.wifiSecurityLabel(wifiRow.modelData));
                            parts.push(wifiRow.sigPct + "%");
                            return parts.join(" · ");
                        }
                        color: wifiRow.isConnected ? Theme.green : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }
                }

                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 6

                    Text {
                        Layout.minimumWidth: 14
                        Layout.preferredWidth: 14
                        Layout.maximumWidth: 14
                        horizontalAlignment: Text.AlignHCenter
                        text: "󰌾"
                        opacity: wifiRow.isSecured ? 1.0 : 0.0
                        color: Theme.textMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                    }

                    // Forget slot — explicit enabled guard prevents invisible click-through
                    Rectangle {
                        readonly property bool canForget: wifiRow.isKnown && !wifiRow.isConnected && !wifiRow.isChanging
                        opacity: canForget ? 1.0 : 0.0
                        enabled: canForget
                        Layout.minimumWidth: 20
                        Layout.preferredWidth: 20
                        Layout.maximumWidth: 20
                        Layout.minimumHeight: 20
                        Layout.preferredHeight: 20
                        Layout.maximumHeight: 20
                        radius: 5
                        color: wifiForgetMouse.containsMouse ? Theme.alpha(Theme.red, 0.20) : Theme.alpha(Theme.textPrimary, 0.07)

                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: wifiForgetMouse.containsMouse ? Theme.red : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Bold
                        }

                        MouseArea {
                            id: wifiForgetMouse
                            anchors.fill: parent
                            enabled: parent.canForget
                            hoverEnabled: parent.canForget
                            cursorShape: Qt.PointingHandCursor
                            onClicked: NetworkService.wifiForgetNet(wifiRow.modelData)
                        }
                    }

                    Rectangle {
                        Layout.minimumWidth: 64
                        Layout.preferredWidth: 64
                        Layout.maximumWidth: 64
                        implicitHeight: 22
                        radius: Theme.radiusSm
                        color: wifiRow.isConnected
                            ? (wifiActMouse.containsMouse ? Theme.dangerTintHover : Theme.dangerTint)
                            : (wifiActMouse.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textPrimary, 0.12))

                        Text {
                            anchors.centerIn: parent
                            text: wifiRow.isChanging ? "…" : (wifiRow.isConnected ? "Disconnect" : "Connect")
                            color: wifiRow.isConnected ? Theme.red : Theme.accent
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: wifiActMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: wifiOverlay.activateNetwork(wifiRow.modelData)
                        }
                    }
                }
            }
        }
    }

    Text {
        anchors.centerIn: parent
        visible: NetworkService.wifiEnabled && NetworkService.wifiNetworks.length === 0
        text: NetworkService.wifiScanning ? "Scanning for networks…" : "No Wi-Fi networks found"
        color: Theme.textMuted
        font.family: Theme.fontUI
        font.pixelSize: 11
    }
}
