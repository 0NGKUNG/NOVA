import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import "../../config"
import "../../services"

// Borderless frosted-glass native session lock surface with choreographed entrance,
// spring-pop password dots, wave-dot authenticating indicator, reactive ambient halo,
// and seamless unblur-into-desktop unlock transition.
Item {
    id: root

    property var surfaceScreen: null

    // Animation progress drivers (0.0 -> 1.0 on lock, 1.0 -> 0.0 on unlock)
    property real backdropProg: 0.0
    property real clockProg: 0.0
    property real authProg: 0.0
    property real chromeProg: 0.0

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

    readonly property color haloColor: {
        if (LockService.unlocking) return Theme.alpha(Theme.green, 0.18);
        if (LockService.errorFlash) return Theme.alpha(Theme.red, 0.16);
        if (LockService.authenticating || pwdInput.text.length > 0) return Theme.alpha(Theme.accent, 0.11);
        return Theme.alpha(Theme.accent, 0.04);
    }

    Component.onCompleted: {
        enterAnim.restart();
        Qt.callLater(() => pwdInput.forceActiveFocus());
    }

    // Choreographed staggered entrance
    ParallelAnimation {
        id: enterAnim

        NumberAnimation {
            target: root
            property: "backdropProg"
            from: 0.0
            to: 1.0
            duration: 420
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
        }

        SequentialAnimation {
            PauseAnimation { duration: 40 }
            NumberAnimation {
                target: root
                property: "clockProg"
                from: 0.0
                to: 1.0
                duration: 380
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
            }
        }

        SequentialAnimation {
            PauseAnimation { duration: 95 }
            NumberAnimation {
                target: root
                property: "authProg"
                from: 0.0
                to: 1.0
                duration: 360
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
            }
        }

        SequentialAnimation {
            PauseAnimation { duration: 145 }
            NumberAnimation {
                target: root
                property: "chromeProg"
                from: 0.0
                to: 1.0
                duration: 320
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
            }
        }
    }

    // Smooth unblur-into-desktop unlock exit (completes before sessionLock.unlock())
    ParallelAnimation {
        id: unlockExitAnim

        NumberAnimation {
            target: root
            property: "chromeProg"
            to: 0.0
            duration: 180
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "authProg"
            to: 0.0
            duration: 210
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "clockProg"
            to: 0.0
            duration: 210
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "backdropProg"
            to: 0.0
            duration: 250
            easing.type: Easing.OutCubic
        }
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
        function onUnlockingChanged() {
            if (LockService.unlocking) {
                enterAnim.stop();
                unlockExitAnim.restart();
            }
        }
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

    // Background canvas: pure black base + blurred zoomed active wallpaper + translucent scrim
    Rectangle {
        anchors.fill: parent
        color: Theme.wallpaperBlack
        opacity: WallpaperService.effectiveSolidBlack ? (0.35 + 0.65 * root.backdropProg) : root.backdropProg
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
            blur: 0.56 * root.backdropProg
            blurMax: 42
            autoPaddingEnabled: false
            scale: 1.0 + 0.05 * root.backdropProg
            transformOrigin: Item.Center
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.alpha(Theme.glassPanel, 0.48 * root.backdropProg)
        }
    }

    // Reactive soft atmospheric halo behind auth stack (zero borders)
    Rectangle {
        id: haloSrc
        anchors.centerIn: parent
        anchors.verticalCenterOffset: 24
        width: 340
        height: 340
        radius: 170
        visible: false
        color: root.haloColor
        Behavior on color { ColorAnimation { duration: 240; easing.type: Easing.OutCubic } }
    }

    MultiEffect {
        anchors.fill: haloSrc
        source: haloSrc
        blurEnabled: true
        blur: 1.0
        blurMax: 64
        autoPaddingEnabled: true
        opacity: root.authProg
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
        opacity: root.chromeProg
        transform: Translate { y: (1.0 - root.chromeProg) * -10 }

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
                Behavior on color { ColorAnimation { duration: 160 } }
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
        anchors.topMargin: Math.max(54, Math.round(parent.height * 0.135))
        spacing: 4
        opacity: root.clockProg
        scale: 0.96 + 0.04 * root.clockProg
        transformOrigin: Item.Center
        transform: Translate { y: (1.0 - root.clockProg) * -22 }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDateTime(lockClock.date, "HH:mm")
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 96
            font.weight: Font.Bold
            font.letterSpacing: -3
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDateTime(lockClock.date, "dddd · MMMM d")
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
        opacity: root.authProg
        scale: 0.95 + 0.05 * root.authProg
        transformOrigin: Item.Center
        transform: Translate { y: (1.0 - root.authProg) * 20 }

        // Dynamic Lock Badge
        Rectangle {
            id: lockBadge
            anchors.horizontalCenter: parent.horizontalCenter
            width: 56
            height: 56
            radius: 28
            color: LockService.unlocking
                ? Theme.alpha(Theme.green, 0.24)
                : (LockService.errorFlash
                    ? Theme.dangerTint
                    : ((LockService.authenticating || pwdInput.text.length > 0)
                        ? Theme.accentTint
                        : Theme.alpha(Theme.glassPanel, 0.65)))
            scale: LockService.unlocking ? 1.12 : ((LockService.authenticating || pwdInput.text.length > 0) ? 1.04 : 1.0)
            Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }

            SequentialAnimation on opacity {
                running: LockService.authenticating && !LockService.unlocking
                loops: Animation.Infinite
                NumberAnimation { to: 0.68; duration: 480; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: 480; easing.type: Easing.InOutSine }
            }

            Text {
                anchors.centerIn: parent
                text: LockService.unlocking ? "󰌿" : "󰌾"
                color: LockService.unlocking
                    ? Theme.green
                    : (LockService.errorFlash
                        ? Theme.red
                        : ((LockService.authenticating || pwdInput.text.length > 0)
                            ? Theme.accent
                            : Theme.textPrimary))
                font.family: Theme.fontIcon
                font.pixelSize: 23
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

        // Password pill with real hidden TextInput + animated spring-pop dot row
        Rectangle {
            id: pwdPill
            anchors.horizontalCenter: parent.horizontalCenter
            width: 288
            height: 46
            radius: 23
            color: LockService.unlocking
                ? Theme.alpha(Theme.green, 0.22)
                : (LockService.errorFlash
                    ? Theme.dangerTint
                    : Theme.alpha(Theme.glassPanel, 0.72))
            Behavior on color { ColorAnimation { duration: 160 } }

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
                    clip: true

                    // Real keyboard sink (invisible, keeps full native editing/shortcuts)
                    TextInput {
                        id: pwdInput
                        anchors.fill: parent
                        opacity: 0.0
                        echoMode: TextInput.Password
                        passwordCharacter: "•"
                        focus: true
                        enabled: !LockService.authenticating && !LockService.unlocking
                        cursorVisible: false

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

                    // Placeholder / status text inside pill
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        text: LockService.unlocking
                            ? "Unlocked"
                            : (LockService.authenticating ? "Authenticating…" : "Password")
                        color: LockService.unlocking ? Theme.green : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        font.weight: LockService.unlocking ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                        opacity: (LockService.passwordText.length === 0 || LockService.authenticating || LockService.unlocking) ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 120 } }
                    }

                    // Spring-pop password dots
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        spacing: 6
                        visible: !LockService.authenticating && !LockService.unlocking && LockService.passwordText.length > 0

                        Repeater {
                            model: Math.min(20, LockService.passwordText.length)
                            delegate: Rectangle {
                                width: 8
                                height: 8
                                radius: 4
                                color: Theme.textPrimary
                                scale: 0.2
                                opacity: 0.0
                                Component.onCompleted: dotPop.start()

                                ParallelAnimation {
                                    id: dotPop
                                    NumberAnimation {
                                        target: dotItem
                                        property: "scale"
                                        from: 0.2
                                        to: 1.0
                                        duration: 140
                                        easing.type: Easing.OutBack
                                    }
                                    NumberAnimation {
                                        target: dotItem
                                        property: "opacity"
                                        from: 0.0
                                        to: 1.0
                                        duration: 110
                                        easing.type: Easing.OutCubic
                                    }
                                }
                                id: dotItem
                            }
                        }

                        Text {
                            visible: LockService.passwordText.length > 20
                            anchors.verticalCenter: parent.verticalCenter
                            text: "+" + (LockService.passwordText.length - 20)
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }
                    }
                }

                // Inline Submit / Wave-Dot Authenticating / Checkmark Pill
                Rectangle {
                    Layout.preferredWidth: 32
                    Layout.preferredHeight: 32
                    radius: 16
                    color: LockService.unlocking
                        ? Theme.alpha(Theme.green, 0.26)
                        : (submitMa.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                    scale: submitMa.pressed ? 0.94 : (submitMa.containsMouse ? 1.06 : 1.0)
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                    Text {
                        anchors.centerIn: parent
                        visible: !LockService.authenticating && !LockService.unlocking
                        text: "→"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: LockService.unlocking
                        text: Icons.check
                        color: Theme.green
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        font.weight: Font.Bold
                    }

                    // Staggered bouncing wave dots while PAM verifies
                    Row {
                        anchors.centerIn: parent
                        visible: LockService.authenticating && !LockService.unlocking
                        spacing: 3

                        Repeater {
                            model: 3
                            delegate: Rectangle {
                                id: waveDot
                                required property int index
                                width: 4
                                height: 4
                                radius: 2
                                color: Theme.accent
                                transform: Translate { id: waveShift; y: 0 }

                                SequentialAnimation {
                                    running: LockService.authenticating && !LockService.unlocking
                                    loops: Animation.Infinite
                                    PauseAnimation { duration: waveDot.index * 110 }
                                    NumberAnimation { target: waveShift; property: "y"; to: -3; duration: 190; easing.type: Easing.OutSine }
                                    NumberAnimation { target: waveShift; property: "y"; to: 0; duration: 190; easing.type: Easing.InSine }
                                    PauseAnimation { duration: 240 }
                                }
                            }
                        }
                    }

                    MouseArea {
                        id: submitMa
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !LockService.authenticating && !LockService.unlocking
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
        opacity: root.chromeProg
        transform: Translate { y: (1.0 - root.chromeProg) * 14 }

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
                    scale: prevMa.pressed ? 0.93 : (prevMa.containsMouse ? 1.08 : 1.0)
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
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
                    scale: playMa.pressed ? 0.93 : (playMa.containsMouse ? 1.08 : 1.0)
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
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
                    scale: nextMa.pressed ? 0.93 : (nextMa.containsMouse ? 1.08 : 1.0)
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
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
        opacity: root.chromeProg
        transform: Translate { y: (1.0 - root.chromeProg) * 12 }

        Rectangle {
            width: 36
            height: 36
            radius: 18
            color: suspMa.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.glassPanel, 0.56)
            scale: suspMa.pressed ? 0.93 : (suspMa.containsMouse ? 1.08 : 1.0)
            Behavior on color { ColorAnimation { duration: 130 } }
            Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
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
            scale: rebMa.pressed ? 0.93 : (rebMa.containsMouse ? 1.08 : 1.0)
            Behavior on color { ColorAnimation { duration: 130 } }
            Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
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
            scale: pwrMa.pressed ? 0.93 : (pwrMa.containsMouse ? 1.08 : 1.0)
            Behavior on color { ColorAnimation { duration: 130 } }
            Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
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
