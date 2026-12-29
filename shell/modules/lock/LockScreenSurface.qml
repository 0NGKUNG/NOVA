import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import "../../config"
import "../../services"

// Borderless frosted-glass native session lock surface (zero borders, zero hardcoded hex).
Item {
    id: root

    property var surfaceScreen: null

    readonly property var activePlayer: MediaViz.activePlayer
    readonly property string trackArt: {
        const pl = root.activePlayer;
        if (!pl) return "";
        const direct = pl.trackArtUrl ? String(pl.trackArtUrl).trim() : "";
        if (direct.length > 0) return direct;
        const meta = pl.metadata;
        return (meta && meta["mpris:artUrl"]) ? String(meta["mpris:artUrl"]).trim() : "";
    }
    readonly property int wallFillMode: {
        const m = WallpaperService.fitMode;
        if (m === "contain") return Image.PreserveAspectFit;
        if (m === "fill") return Image.Stretch;
        return Image.PreserveAspectCrop;
    }

    opacity: 0.0
    Component.onCompleted: {
        fadeInAnim.restart();
        Qt.callLater(() => pwdInput.forceActiveFocus());
    }

    NumberAnimation {
        id: fadeInAnim
        target: root
        property: "opacity"
        from: 0.0
        to: 1.0
        duration: 220
        easing.type: Easing.OutCubic
    }

    SystemClock {
        id: lockClock
        precision: SystemClock.Seconds
    }

    SequentialAnimation {
        id: shakeAnim
        NumberAnimation { target: pwdTranslate; property: "x"; to: -10; duration: 40; easing.type: Easing.OutQuad }
        NumberAnimation { target: pwdTranslate; property: "x"; to:  10; duration: 55; easing.type: Easing.InOutQuad }
        NumberAnimation { target: pwdTranslate; property: "x"; to:  -6; duration: 55; easing.type: Easing.InOutQuad }
        NumberAnimation { target: pwdTranslate; property: "x"; to:   6; duration: 50; easing.type: Easing.InOutQuad }
        NumberAnimation { target: pwdTranslate; property: "x"; to:   0; duration: 50; easing.type: Easing.OutQuad }
    }

    Connections {
        target: LockService
        function onErrorFlashChanged() {
            if (LockService.errorFlash) shakeAnim.restart();
        }
        function onFocusPasswordRequested() {
            Qt.callLater(() => pwdInput.forceActiveFocus());
        }
        function onPasswordTextChanged() {
            if (pwdInput.text !== LockService.passwordText) {
                pwdInput.text = LockService.passwordText;
            }
        }
    }

    // Background canvas: pure black base + blurred active wallpaper + translucent scrim
    Rectangle {
        anchors.fill: parent
        color: Theme.wallpaperBlack
    }

    Item {
        anchors.fill: parent
        visible: !WallpaperService.effectiveSolidBlack && WallpaperService.effectiveUrl.length > 0

        Image {
            id: bgImage
            anchors.fill: parent
            source: WallpaperService.effectiveUrl
            fillMode: root.wallFillMode
            asynchronous: true
            cache: false
            visible: false
        }

        MultiEffect {
            anchors.fill: parent
            source: bgImage
            blurEnabled: true
            blur: 0.52
            blurMax: 42
            autoPaddingEnabled: false
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.alpha(Theme.glassPanel, 0.45)
        }
    }

    // Click anywhere on background to refocus password input
    MouseArea {
        anchors.fill: parent
        onClicked: pwdInput.forceActiveFocus()
    }

    // Top-right frosted status capsule (EN/TH layout · Network · Battery)
    Rectangle {
        anchors.top: parent.top
        anchors.topMargin: 22
        anchors.right: parent.right
        anchors.rightMargin: 26
        height: 32
        width: statusRow.implicitWidth + 24
        radius: 16
        color: Theme.alpha(Theme.glassPanel, 0.56)

        Row {
            id: statusRow
            anchors.centerIn: parent
            spacing: 12

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: DesktopService.keyboardLayout
                color: DesktopService.keyboardLayout === "TH" ? Theme.peach : Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: NetworkService.networkIcon
                color: NetworkService.networkConnected ? Theme.textPrimary : Theme.textMuted
                font.family: Theme.fontIcon
                font.pixelSize: 13
            }

            Row {
                visible: PowerDisplayService.hasBattery
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: PowerDisplayService.batteryIcon
                    color: PowerDisplayService.batteryCritical ? Theme.red : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: PowerDisplayService.batteryPercent + "%"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
            }
        }
    }

    // Upper-center hero clock & date
    Column {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: Math.max(56, Math.round(parent.height * 0.14))
        spacing: 4

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDateTime(lockClock.date, "HH:mm")
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 88
            font.weight: Font.DemiBold
            font.letterSpacing: -2
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDateTime(lockClock.date, "dddd, MMMM d")
            color: Theme.textSecondary
            font.family: Theme.fontUI
            font.pixelSize: 16
            font.weight: Font.Medium
        }
    }

    // Center authentication stack (strictly borderless, tonal surface layering only)
    Column {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: 24
        spacing: 14

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 52
            height: 52
            radius: 26
            color: Theme.alpha(Theme.glassPanel, 0.65)

            Text {
                anchors.centerIn: parent
                text: "󰌾"
                color: LockService.errorFlash ? Theme.red : Theme.textPrimary
                font.family: Theme.fontIcon
                font.pixelSize: 22
                Behavior on color { ColorAnimation { duration: 160 } }
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: LockService.currentUser.length > 0 ? LockService.currentUser : "Session Locked"
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 14
            font.weight: Font.Medium
        }

        // Password pill
        Rectangle {
            id: pwdPill
            anchors.horizontalCenter: parent.horizontalCenter
            width: 284
            height: 44
            radius: 22
            color: LockService.errorFlash
                ? Theme.dangerTint
                : Theme.alpha(Theme.glassPanel, 0.72)
            Behavior on color { ColorAnimation { duration: 150 } }

            transform: Translate { id: pwdTranslate; x: 0 }

            MouseArea {
                anchors.fill: parent
                onClicked: pwdInput.forceActiveFocus()
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 18
                anchors.rightMargin: 7
                spacing: 8

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    TextInput {
                        id: pwdInput
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        echoMode: TextInput.Password
                        passwordCharacter: "•"
                        focus: true
                        enabled: !LockService.authenticating
                        color: Theme.textPrimary
                        selectionColor: Theme.selectionBg
                        selectedTextColor: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 14
                        clip: true

                        onTextChanged: {
                            if (LockService.passwordText !== text) {
                                LockService.passwordText = text;
                            }
                            if (text.length > 0 && LockService.statusMessage.length > 0) {
                                LockService.statusMessage = "";
                            }
                        }

                        Keys.onReturnPressed: LockService.submitPassword()
                        Keys.onEnterPressed: LockService.submitPassword()
                        Keys.onEscapePressed: LockService.clearInput()
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        visible: pwdInput.text.length === 0
                        text: LockService.authenticating ? "Checking…" : "Password"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    radius: 15
                    color: submitMa.containsMouse ? Theme.islandPillHover : Theme.islandPill
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Text {
                        anchors.centerIn: parent
                        text: LockService.authenticating ? "···" : "→"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: submitMa
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !LockService.authenticating
                        cursorShape: Qt.PointingHandCursor
                        onClicked: LockService.submitPassword()
                    }
                }
            }
        }

        // Subtle error/status line (reserved height prevents vertical jump)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            height: 18
            text: LockService.statusMessage
            color: Theme.red
            font.family: Theme.fontUI
            font.pixelSize: 11
            font.weight: Font.Medium
            opacity: LockService.statusMessage.length > 0 ? 1.0 : 0.0
            Behavior on opacity { NumberAnimation { duration: 140 } }
        }
    }

    // Lower-center compact media controls pill (only when an MPRIS player is active)
    Rectangle {
        visible: root.activePlayer !== null
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 42
        width: Math.min(360, parent.width - 64)
        height: 56
        radius: Theme.radiusXl
        color: Theme.alpha(Theme.glassPanel, 0.68)

        MouseArea {
            anchors.fill: parent
            onClicked: mouse => mouse.accepted = true
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 12
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 40
                Layout.preferredHeight: 40
                radius: Theme.radiusMd
                clip: true
                color: Theme.surfaceCard

                Image {
                    anchors.fill: parent
                    visible: root.trackArt.length > 0
                    source: root.trackArt
                    sourceSize: Qt.size(80, 80)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                }

                Text {
                    anchors.centerIn: parent
                    visible: root.trackArt.length === 0
                    text: Icons.music
                    color: Theme.textMuted
                    font.family: Theme.fontIcon
                    font.pixelSize: 16
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: root.activePlayer ? String(root.activePlayer.trackTitle || "Unknown track") : ""
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: root.activePlayer ? String(root.activePlayer.trackArtist || root.activePlayer.identity || "") : ""
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }
            }

            Row {
                spacing: 2

                Rectangle {
                    width: 28
                    height: 28
                    radius: 14
                    color: prevMa.containsMouse ? Theme.glassPillHover : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: Icons.prev
                        color: Theme.textSecondary
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: prevMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { if (root.activePlayer) root.activePlayer.previous(); }
                    }
                }

                Rectangle {
                    width: 28
                    height: 28
                    radius: 14
                    color: playMa.containsMouse ? Theme.islandPillHover : Theme.islandPill
                    Text {
                        anchors.centerIn: parent
                        text: (root.activePlayer && root.activePlayer.isPlaying) ? Icons.pause : Icons.play
                        color: Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: playMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { if (root.activePlayer) root.activePlayer.togglePlaying(); }
                    }
                }

                Rectangle {
                    width: 28
                    height: 28
                    radius: 14
                    color: nextMa.containsMouse ? Theme.glassPillHover : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: Icons.next
                        color: Theme.textSecondary
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: nextMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { if (root.activePlayer) root.activePlayer.next(); }
                    }
                }
            }
        }
    }

    // Bottom-right quiet power actions
    Row {
        anchors.right: parent.right
        anchors.rightMargin: 26
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 26
        spacing: 8

        Rectangle {
            width: 36
            height: 36
            radius: 18
            color: suspMa.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.glassPanel, 0.56)
            Behavior on color { ColorAnimation { duration: 130 } }
            Text {
                anchors.centerIn: parent
                text: "󰤄"
                color: Theme.textSecondary
                font.family: Theme.fontIcon
                font.pixelSize: 14
            }
            MouseArea {
                id: suspMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: LockService.powerAction("suspend")
            }
        }

        Rectangle {
            width: 36
            height: 36
            radius: 18
            color: rebMa.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.glassPanel, 0.56)
            Behavior on color { ColorAnimation { duration: 130 } }
            Text {
                anchors.centerIn: parent
                text: "󰜉"
                color: Theme.textSecondary
                font.family: Theme.fontIcon
                font.pixelSize: 14
            }
            MouseArea {
                id: rebMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: LockService.powerAction("reboot")
            }
        }

        Rectangle {
            width: 36
            height: 36
            radius: 18
            color: pwrMa.containsMouse ? Theme.powerHoverBg : Theme.alpha(Theme.glassPanel, 0.56)
            Behavior on color { ColorAnimation { duration: 130 } }
            Text {
                anchors.centerIn: parent
                text: Icons.power
                color: pwrMa.containsMouse ? Theme.red : Theme.textSecondary
                font.family: Theme.fontIcon
                font.pixelSize: 14
            }
            MouseArea {
                id: pwrMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: LockService.powerAction("poweroff")
            }
        }
    }
}
