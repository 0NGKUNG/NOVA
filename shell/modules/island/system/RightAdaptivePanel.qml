import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Column 3 Top: Adaptive slim DND strip <-> Notifications inbox <-> lazy Wi-Fi / BT / Sound / Display overlays.
Rectangle {
    id: panel

    // "" (closed) | "wifi" | "bluetooth" | "sound" | "display"
    property string rightPanelMode: ""
    property string _overlayKind: "wifi"

    readonly property bool inConnectivity: panel.rightPanelMode === "wifi" || panel.rightPanelMode === "bluetooth"
    readonly property bool inSound: panel.rightPanelMode === "sound"
    readonly property bool inDisplay: panel.rightPanelMode === "display"
    readonly property bool inOverlay: inConnectivity || inSound || inDisplay
    readonly property bool isBt: panel._overlayKind === "bluetooth"
    readonly property bool radioOn: isBt ? BluetoothService.btEnabled : NetworkService.wifiEnabled
    readonly property bool isScanning: isBt ? BluetoothService.btDiscovering : NetworkService.wifiActivelyScanning
    readonly property int totalAlertCount: NotifService.count + MissionControlService.pendingApprovals.length + MissionControlService.pendingQuestions.length
    readonly property bool isNotifsCompact: !panel.inOverlay && panel.totalAlertCount === 0
    readonly property bool passwordInputFocused: !!(wifiLoader.item && wifiLoader.item.passwordInputFocused)

    // Safe clamped target height for sibling MediaPlayerCard (never goes negative)
    readonly property int targetMediaHeight: {
        if (panel.inOverlay) return 130;
        if (panel.totalAlertCount === 0) return 306;
        const innerH = notifLoader.item ? Math.ceil(notifLoader.item.contentHeight) : 0;
        const needed = Math.min(260, innerH + 53);
        return Math.max(82, 342 - needed);
    }

    onRightPanelModeChanged: {
        if (panel.rightPanelMode === "wifi" || panel.rightPanelMode === "bluetooth") {
            panel._overlayKind = panel.rightPanelMode;
        }
    }

    Timer {
        id: btScanTimeout
        interval: 15000
        repeat: false
        onTriggered: BluetoothService.setBtDiscovering(false)
    }

    function stopBtScanTimeout() { btScanTimeout.stop(); }
    function restartBtScanTimeout() { btScanTimeout.restart(); }

    function setPanel(mode) {
        const next = mode || "";
        NetworkService.wifiPanelOpen = (next === "wifi");
        BluetoothService.btPanelOpen = (next === "bluetooth");
        if (next !== "wifi") {
            if (wifiLoader.item) wifiLoader.item.cancelPassword();
            NetworkService.setWifiScanning(false);
        }
        if (next !== "bluetooth") {
            btScanTimeout.stop();
            BluetoothService.setBtDiscovering(false);
        }
        panel.rightPanelMode = next;
        if (next === "wifi") {
            if (NetworkService.wifiEnabled) NetworkService.requestWifiRescan();
        } else if (next === "bluetooth") {
            if (BluetoothService.btEnabled) {
                BluetoothService.requestBtScan();
                btScanTimeout.restart();
            }
        } else if (next === "sound") {
            AudioService.refreshAudioSinks();
        } else if (next === "display") {
            PowerDisplayService.refreshDisplays();
        }
        if (IslandState.activeTab === "system" && next !== "wifi" && IslandState.navZone === "content") {
            IslandState.navZone = "main";
        }
    }

    function togglePanel(mode) {
        panel.setPanel(panel.rightPanelMode === mode ? "" : mode);
    }

    function resetPanel() {
        panel.setPanel("");
    }

    function handleEscape() {
        if (wifiLoader.item && wifiLoader.item.hasPasswordPrompt) {
            wifiLoader.item.cancelPassword();
            return true;
        }
        if (panel.rightPanelMode !== "") {
            panel.resetPanel();
            return true;
        }
        return false;
    }

    Component.onDestruction: {
        btScanTimeout.stop();
        NetworkService.wifiPanelOpen = false;
        BluetoothService.btPanelOpen = false;
        NetworkService.setWifiScanning(false);
        BluetoothService.setBtDiscovering(false);
    }

    Layout.fillWidth: true
    Layout.fillHeight: true
    radius: panel.isNotifsCompact ? 11 : 13
    color: (panel.isNotifsCompact && NotifService.dnd) ? Theme.alpha(Theme.mauve, 0.14) : Theme.surfaceCard
    clip: true

    Behavior on color { ColorAnimation { duration: 140 } }

    // Unified Adaptive Header
    Item {
        id: headerBar
        anchors.top: parent.top
        anchors.topMargin: panel.isNotifsCompact ? 5 : 8
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.right: parent.right
        anchors.rightMargin: 9
        height: 26

        MouseArea {
            anchors.fill: parent
            enabled: panel.isNotifsCompact
            cursorShape: Qt.PointingHandCursor
            onClicked: NotifService.toggleDnd()
        }

        // Notifications header
        RowLayout {
            anchors.fill: parent
            spacing: 7
            opacity: !panel.inOverlay ? 1.0 : 0.0
            visible: opacity > 0.01
            enabled: !panel.inOverlay
            Behavior on opacity {
                NumberAnimation { duration: !panel.inOverlay ? 150 : 90; easing.type: !panel.inOverlay ? Easing.OutQuart : Easing.OutQuad }
            }

            Text {
                visible: panel.isNotifsCompact
                text: NotifService.dnd ? "󰍶" : "󰂚"
                color: NotifService.dnd ? Theme.mauve : Theme.textMuted
                font.family: Theme.fontIcon
                font.pixelSize: 12
            }

            Text {
                text: "Notifications"
                color: (panel.isNotifsCompact && NotifService.dnd) ? Theme.alpha(Theme.textPrimary, 0.90) : Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: panel.isNotifsCompact ? 11 : 12
                font.weight: panel.isNotifsCompact ? Font.DemiBold : Font.Bold
            }

            Rectangle {
                visible: NotifService.dnd && !panel.isNotifsCompact
                implicitWidth: dndBadgeTxt.implicitWidth + 8
                implicitHeight: 16
                radius: Theme.radiusXs
                color: Theme.alpha(Theme.mauve, 0.18)

                Text {
                    id: dndBadgeTxt
                    anchors.centerIn: parent
                    text: "DND"
                    color: Theme.mauve
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                    font.weight: Font.Bold
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                visible: panel.isNotifsCompact
                text: NotifService.dnd ? "Silenced" : "All caught up"
                color: NotifService.dnd ? Theme.mauve : Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: NotifService.dnd ? Font.DemiBold : Font.Normal
            }

            Rectangle {
                visible: NotifService.count > 0
                implicitWidth: clrAllTxt.implicitWidth + 10
                implicitHeight: 20
                radius: Theme.radiusSm
                color: clrAllMouse.containsMouse ? Theme.alpha(Theme.red, 0.21) : Theme.alpha(Theme.textPrimary, 0.09)
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    id: clrAllTxt
                    anchors.centerIn: parent
                    text: "Clear"
                    color: clrAllMouse.containsMouse ? Theme.red : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: clrAllMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (notifLoader.item && typeof notifLoader.item.clearAllAnimated === "function") {
                            notifLoader.item.clearAllAnimated();
                        } else {
                            NotifService.clearAll();
                        }
                    }
                }
            }
        }

        // Connectivity header (Wi-Fi / Bluetooth)
        RowLayout {
            anchors.fill: parent
            spacing: 7
            opacity: panel.inConnectivity ? 1.0 : 0.0
            visible: opacity > 0.01
            enabled: panel.inConnectivity
            Behavior on opacity {
                NumberAnimation { duration: panel.inConnectivity ? 150 : 90; easing.type: panel.inConnectivity ? Easing.OutQuart : Easing.OutQuad }
            }

            Rectangle {
                Layout.minimumWidth: 22
                Layout.preferredWidth: 22
                Layout.maximumWidth: 22
                Layout.minimumHeight: 22
                Layout.preferredHeight: 22
                Layout.maximumHeight: 22
                radius: 11
                color: Theme.alpha(panel.isBt ? Theme.lavender : Theme.accent, 0.19)
                Behavior on color { ColorAnimation { duration: 180 } }

                Text {
                    anchors.centerIn: parent
                    text: panel.isBt ? "󰂯" : "󰤨"
                    color: panel.isBt ? Theme.lavender : Theme.accent
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                    Behavior on color { ColorAnimation { duration: 180 } }
                }
            }

            Text {
                text: panel.isBt ? "Bluetooth" : "Wi-Fi"
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.Bold
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                visible: panel.radioOn
                implicitWidth: scanRow.implicitWidth + 12
                implicitHeight: 20
                radius: Theme.radiusSm
                color: panel.isScanning
                    ? Theme.alpha(panel.isBt ? Theme.lavender : Theme.accent, 0.18)
                    : (scanMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceChip)
                Behavior on implicitWidth { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 160 } }

                Row {
                    id: scanRow
                    anchors.centerIn: parent
                    spacing: 4

                    Text {
                        id: scanSpinIcon
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰑐"
                        color: panel.isScanning ? (panel.isBt ? Theme.lavender : Theme.accent) : Theme.textSecondary
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                        rotation: 0

                        RotationAnimator on rotation {
                            from: 0
                            to: 360
                            duration: 900
                            loops: Animation.Infinite
                            running: panel.inConnectivity && panel.radioOn && panel.isScanning && IslandState.open
                            onRunningChanged: { if (!running) scanSpinIcon.rotation = 0; }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: panel.isScanning ? "Scanning" : "Scan"
                        color: panel.isScanning ? (panel.isBt ? Theme.lavender : Theme.accent) : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Medium
                    }
                }

                MouseArea {
                    id: scanMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (panel.isBt) {
                            if (BluetoothService.btDiscovering) {
                                btScanTimeout.stop();
                                BluetoothService.setBtDiscovering(false);
                            } else {
                                BluetoothService.requestBtScan();
                                btScanTimeout.restart();
                            }
                        } else {
                            NetworkService.toggleWifiScanning();
                        }
                    }
                }
            }

            // Radio toggle switch
            Rectangle {
                Layout.minimumWidth: 36
                Layout.preferredWidth: 36
                Layout.maximumWidth: 36
                Layout.minimumHeight: 20
                Layout.preferredHeight: 20
                Layout.maximumHeight: 20
                radius: 10
                color: panel.radioOn ? (panel.isBt ? Theme.lavender : Theme.accent) : Theme.alpha(Theme.textPrimary, 0.16)
                Behavior on color { ColorAnimation { duration: 180 } }

                Rectangle {
                    width: 14
                    height: 14
                    radius: 7
                    y: 3
                    x: panel.radioOn ? 19 : 3
                    color: Theme.textPrimary
                    Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (panel.isBt) {
                            const willEnable = !BluetoothService.btEnabled;
                            if (!willEnable) {
                                btScanTimeout.stop();
                                BluetoothService.setBtDiscovering(false);
                            } else {
                                btScanTimeout.restart();
                            }
                            BluetoothService.toggleBluetooth();
                        } else {
                            const willEnable = !NetworkService.wifiEnabled;
                            NetworkService.toggleWifi();
                            if (!willEnable) {
                                if (wifiLoader.item) wifiLoader.item.cancelPassword();
                                NetworkService.setWifiScanning(false);
                            }
                        }
                    }
                }
            }

            Rectangle {
                width: 22
                height: 22
                radius: 11
                color: closeConnMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.16) : Theme.surfaceCard

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: closeConnMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 13
                    font.weight: Font.Bold
                }

                MouseArea {
                    id: closeConnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: panel.resetPanel()
                }
            }
        }

        // Sound output header
        RowLayout {
            anchors.fill: parent
            spacing: 7
            opacity: panel.inSound ? 1.0 : 0.0
            visible: opacity > 0.01
            enabled: panel.inSound
            Behavior on opacity {
                NumberAnimation { duration: panel.inSound ? 150 : 90; easing.type: panel.inSound ? Easing.OutQuart : Easing.OutQuad }
            }

            Rectangle {
                Layout.minimumWidth: 22
                Layout.preferredWidth: 22
                Layout.maximumWidth: 22
                Layout.minimumHeight: 22
                Layout.preferredHeight: 22
                Layout.maximumHeight: 22
                radius: 11
                color: Theme.alpha(Theme.cyan, 0.19)

                Text {
                    anchors.centerIn: parent
                    text: "󰋋"
                    color: Theme.cyan
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }
            }

            Text {
                text: "Sound Output"
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.Bold
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                implicitWidth: sndRefreshTxt.implicitWidth + 12
                implicitHeight: 20
                radius: Theme.radiusSm
                color: sndRefreshMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceChip

                Text {
                    id: sndRefreshTxt
                    anchors.centerIn: parent
                    text: "󰑐 Refresh"
                    color: Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                }

                MouseArea {
                    id: sndRefreshMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: AudioService.refreshAudioSinks()
                }
            }

            Rectangle {
                width: 22
                height: 22
                radius: 11
                color: closeSoundMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.16) : Theme.surfaceCard

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: closeSoundMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 13
                    font.weight: Font.Bold
                }

                MouseArea {
                    id: closeSoundMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: panel.resetPanel()
                }
            }
        }

        // Display cast header
        RowLayout {
            anchors.fill: parent
            spacing: 7
            opacity: panel.inDisplay ? 1.0 : 0.0
            visible: opacity > 0.01
            enabled: panel.inDisplay
            Behavior on opacity {
                NumberAnimation { duration: panel.inDisplay ? 150 : 90; easing.type: panel.inDisplay ? Easing.OutQuart : Easing.OutQuad }
            }

            Rectangle {
                Layout.minimumWidth: 22
                Layout.preferredWidth: 22
                Layout.maximumWidth: 22
                Layout.minimumHeight: 22
                Layout.preferredHeight: 22
                Layout.maximumHeight: 22
                radius: 11
                color: Theme.alpha(Theme.mauve, 0.19)

                Text {
                    anchors.centerIn: parent
                    text: "󰍹"
                    color: Theme.mauve
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }
            }

            Text {
                text: "Display Cast"
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.Bold
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                implicitWidth: dspRefreshTxt.implicitWidth + 12
                implicitHeight: 20
                radius: Theme.radiusSm
                color: dspRefreshMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceChip

                Text {
                    id: dspRefreshTxt
                    anchors.centerIn: parent
                    text: "󰑐 Detect"
                    color: Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                }

                MouseArea {
                    id: dspRefreshMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: PowerDisplayService.refreshDisplays()
                }
            }

            Rectangle {
                width: 22
                height: 22
                radius: 11
                color: closeDispMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.16) : Theme.surfaceCard

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: closeDispMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 13
                    font.weight: Font.Bold
                }

                MouseArea {
                    id: closeDispMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: panel.resetPanel()
                }
            }
        }
    }

    // Divider + scanning shimmer bar
    Rectangle {
        id: headerDivider
        anchors.top: headerBar.bottom
        anchors.topMargin: 5
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.right: parent.right
        anchors.rightMargin: 8
        height: (panel.inConnectivity && panel.isScanning) ? 2 : 1
        opacity: panel.inConnectivity ? 1.0 : 0.0
        clip: true
        color: Theme.alpha(Theme.textPrimary, 0.09)

        Behavior on opacity { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
        Behavior on height { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

        Rectangle {
            id: scanShimmer
            visible: panel.inConnectivity && panel.radioOn && panel.isScanning
            width: Math.max(40, headerDivider.width * 0.42)
            height: parent.height
            x: -width

            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.5; color: panel.isBt ? Theme.lavender : Theme.accent }
                GradientStop { position: 1.0; color: "transparent" }
            }

            NumberAnimation on x {
                from: -scanShimmer.width
                to: headerDivider.width
                duration: 1150
                loops: Animation.Infinite
                easing.type: Easing.InOutSine
                running: scanShimmer.visible && IslandState.open
            }
        }
    }

    // Lazy Body Loaders
    Item {
        anchors.top: headerDivider.bottom
        anchors.topMargin: 5
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 8
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.right: parent.right
        anchors.rightMargin: 8
        clip: true

        Loader {
            id: notifLoader
            anchors.fill: parent
            active: panel.rightPanelMode === "" && !panel.isNotifsCompact
            sourceComponent: NotificationsInbox {}
        }

        Loader {
            id: wifiLoader
            anchors.fill: parent
            active: panel.rightPanelMode === "wifi"
            sourceComponent: WifiOverlay {}
        }

        Loader {
            id: btLoader
            anchors.fill: parent
            active: panel.rightPanelMode === "bluetooth"
            sourceComponent: BluetoothOverlay {
                onScanTimeoutRestartRequested: btScanTimeout.restart()
                onScanTimeoutStopRequested: btScanTimeout.stop()
            }
        }

        Loader {
            id: soundLoader
            anchors.fill: parent
            active: panel.rightPanelMode === "sound"
            sourceComponent: SoundOverlay {}
        }

        Loader {
            id: displayLoader
            anchors.fill: parent
            active: panel.rightPanelMode === "display"
            sourceComponent: DisplayOverlay {}
        }
    }
}
