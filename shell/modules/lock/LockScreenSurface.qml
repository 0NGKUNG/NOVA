import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import "../../config"
import "../../services"

// Pure monochrome frosted-glass native session lock surface:
// - Zero blue/accent glow, zero radial gradients, zero borders.
// - Zero-flash dark backdrop: permanent black base + single opacity-driven blurred & scrimmed stage.
// - Incremental ListModel password dots with smooth animated appear and disappear (zero rebuilds).
Item {
    id: root

    property var surfaceScreen: null

    // Animation progress drivers (0.0 -> 1.0 on lock, 1.0 -> 0.0 on unlock)
    property real backdropProg: 0.0
    property real clockProg: 0.0
    property real authProg: 0.0
    property real chromeProg: 0.0
    property bool _enterStarted: false
    property int _nextDotId: 1
    property int _lastPwdLen: 0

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

    ListModel {
        id: dotsModel
    }

    function activeDotCount() {
        let count = 0;
        for (let i = 0; i < dotsModel.count; i++) {
            if (!dotsModel.get(i).leaving) count += 1;
        }
        return count;
    }

    function pruneDot(targetUid) {
        for (let i = 0; i < dotsModel.count; i++) {
            const row = dotsModel.get(i);
            if (row.uid === targetUid && row.leaving) {
                dotsModel.remove(i);
                return;
            }
        }
    }

    function syncDots(targetLen) {
        const want = Math.min(20, Math.max(0, targetLen));
        let active = root.activeDotCount();
        while (active < want) {
            dotsModel.append({ uid: root._nextDotId, leaving: false });
            root._nextDotId += 1;
            active += 1;
        }
        for (let i = dotsModel.count - 1; i >= 0 && active > want; i--) {
            if (!dotsModel.get(i).leaving) {
                dotsModel.setProperty(i, "leaving", true);
                active -= 1;
            }
        }
    }

    function startEnterWhenReady() {
        if (root._enterStarted) return;
        root._enterStarted = true;
        enterFallbackTimer.stop();
        enterAnim.restart();
    }

    Timer {
        id: enterFallbackTimer
        interval: 120
        repeat: false
        onTriggered: root.startEnterWhenReady()
    }

    Component.onCompleted: {
        root._lastPwdLen = LockService.passwordText.length;
        root.syncDots(root._lastPwdLen);
        if (WallpaperService.effectiveSolidBlack
            || WallpaperService.effectiveUrl.length === 0
            || bgBlurSource.status === Image.Ready) {
            root.startEnterWhenReady();
        } else {
            enterFallbackTimer.restart();
        }
        Qt.callLater(() => pwdInput.forceActiveFocus());
    }

    // Crisp zero-flash expo-out entrance (permanent dark base + alpha-blended cached blur & scrim)
    ParallelAnimation {
        id: enterAnim

        NumberAnimation {
            target: root
            property: "backdropProg"
            from: 0.0
            to: 1.0
            duration: 380
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.16, 1.0, 0.30, 1.0, 1.0, 1.0]
        }

        SequentialAnimation {
            PauseAnimation { duration: 30 }
            NumberAnimation {
                target: root
                property: "clockProg"
                from: 0.0
                to: 1.0
                duration: 340
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.16, 1.0, 0.30, 1.0, 1.0, 1.0]
            }
        }

        SequentialAnimation {
            PauseAnimation { duration: 75 }
            NumberAnimation {
                target: root
                property: "authProg"
                from: 0.0
                to: 1.0
                duration: 330
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.16, 1.0, 0.30, 1.0, 1.0, 1.0]
            }
        }

        SequentialAnimation {
            PauseAnimation { duration: 115 }
            NumberAnimation {
                target: root
                property: "chromeProg"
                from: 0.0
                to: 1.0
                duration: 300
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.16, 1.0, 0.30, 1.0, 1.0, 1.0]
            }
        }
    }

    // Brief green confirmation beat (60 ms), then smooth zero-flash dark exit (250 ms)
    SequentialAnimation {
        id: unlockExitAnim
        PauseAnimation { duration: 60 }
        ParallelAnimation {
            NumberAnimation {
                target: root
                property: "chromeProg"
                to: 0.0
                duration: 180
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.4, 0.0, 0.2, 1.0, 1.0, 1.0]
            }
            NumberAnimation {
                target: root
                property: "authProg"
                to: 0.0
                duration: 210
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.4, 0.0, 0.2, 1.0, 1.0, 1.0]
            }
            NumberAnimation {
                target: root
                property: "clockProg"
                to: 0.0
                duration: 220
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.4, 0.0, 0.2, 1.0, 1.0, 1.0]
            }
            NumberAnimation {
                target: root
                property: "backdropProg"
                to: 0.0
                duration: 250
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.4, 0.0, 0.2, 1.0, 1.0, 1.0]
            }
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

    SequentialAnimation {
        id: pillPulseAnim
        NumberAnimation { target: pwdPill; property: "scale"; to: 1.015; duration: 45; easing.type: Easing.OutQuad }
        NumberAnimation { target: pwdPill; property: "scale"; to: 1.0; duration: 65; easing.type: Easing.OutCubic }
    }

    Connections {
        target: LockService
        function onAuthenticatingChanged() {
            if (LockService.authenticating) {
                dotsModel.clear();
            }
        }
        function onUnlockingChanged() {
            if (LockService.unlocking) {
                dotsModel.clear();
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
            const curLen = LockService.passwordText.length;
            const prevLen = root._lastPwdLen;
            root._lastPwdLen = curLen;
            root.syncDots(curLen);
            if (curLen > prevLen && !LockService.authenticating && !LockService.unlocking) {
                pillPulseAnim.restart();
            }
            if (pwdInput.text !== LockService.passwordText) {
                pwdInput.text = LockService.passwordText;
            }
        }
    }

    // Permanent solid black base prevents any unscrimmed bright-wallpaper flash on frame 0 or exit.
    Rectangle {
        anchors.fill: parent
        color: Theme.wallpaperBlack
        opacity: 1.0
    }

    // Single opacity-driven backdrop stage: cached half-res blur + permanent dark scrim always bound together.
    Item {
        id: bgStage
        anchors.fill: parent
        visible: !WallpaperService.effectiveSolidBlack && WallpaperService.effectiveUrl.length > 0
        opacity: root.backdropProg
        scale: LockService.unlocking
            ? (0.985 + 0.015 * root.backdropProg)
            : (1.03 - 0.03 * root.backdropProg)
        transformOrigin: Item.Center

        Image {
            id: bgBlurSource
            anchors.fill: parent
            source: WallpaperService.effectiveUrl
            sourceSize: Qt.size(Math.max(1, Math.round(root.width * 0.45)), Math.max(1, Math.round(root.height * 0.45)))
            fillMode: root.wallFillMode
            asynchronous: true
            cache: true
            visible: false
            onStatusChanged: {
                if (status === Image.Ready && !root._enterStarted) {
                    root.startEnterWhenReady();
                }
            }
        }

        MultiEffect {
            id: bgBlurLayer
            anchors.fill: parent
            source: bgBlurSource
            visible: bgBlurSource.status === Image.Ready
            blurEnabled: true
            blur: 0.85
            blurMax: 36
            autoPaddingEnabled: false
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.alpha(Theme.glassPanel, 0.54)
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
        color: Theme.alpha(Theme.glassPanel, 0.58)
        opacity: root.chromeProg
        transform: Translate { y: (1.0 - root.chromeProg) * -8 }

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
                Behavior on color { ColorAnimation { duration: 150 } }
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
        spacing: 2
        opacity: root.clockProg
        scale: 0.97 + 0.03 * root.clockProg
        transformOrigin: Item.Center
        transform: Translate { y: (1.0 - root.clockProg) * (LockService.unlocking ? -18 : -16) }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDateTime(lockClock.date, "HH:mm")
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 104
            font.weight: Font.DemiBold
            font.letterSpacing: -3
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDateTime(lockClock.date, "dddd, MMMM d")
            color: Theme.textSecondary
            font.family: Theme.fontUI
            font.pixelSize: 15
            font.weight: Font.Medium
        }
    }

    // Center authentication stack (pure monochrome frosted glass, zero borders)
    Column {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: 28
        spacing: 12
        opacity: root.authProg
        scale: (LockService.unlocking ? 0.96 : 0.97) + (LockService.unlocking ? 0.04 : 0.03) * root.authProg
        transformOrigin: Item.Center
        transform: Translate { y: (1.0 - root.authProg) * 16 }

        // Clean inline lock glyph + username
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 7

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: LockService.unlocking ? "󰌿" : "󰌾"
                color: LockService.unlocking
                    ? Theme.green
                    : (LockService.errorFlash ? Theme.red : Theme.textSecondary)
                font.family: Theme.fontIcon
                font.pixelSize: 14
                Behavior on color { ColorAnimation { duration: 150 } }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: LockService.currentUser.length > 0 ? LockService.currentUser : "Session Locked"
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 14
                font.weight: Font.Medium
            }
        }

        // Monochrome frosted password pill with flicker-free centered ListModel dots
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

            // Hidden real TextInput keeping full keyboard editing & shortcuts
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

            // Placeholder / state text (centered cleanly)
            Text {
                anchors.centerIn: parent
                text: LockService.unlocking
                    ? "Unlocked"
                    : (LockService.authenticating ? "Checking" : "Enter password")
                color: LockService.unlocking ? Theme.green : Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 13
                font.weight: LockService.unlocking ? Font.DemiBold : Font.Normal
                opacity: (LockService.passwordText.length === 0 && !LockService.authenticating) || LockService.unlocking ? 1.0 : 0.0
                Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            }

            // Centered incremental ListModel dot row (ONLY new dot animates, existing dots glide)
            Item {
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.leftMargin: 36
                anchors.right: parent.right
                anchors.rightMargin: 38
                clip: true
                visible: !LockService.authenticating && !LockService.unlocking

                Row {
                    id: dotsRow
                    anchors.centerIn: parent
                    spacing: 0

                    Repeater {
                        model: dotsModel
                        delegate: Item {
                            id: dotSlot
                            required property int uid
                            required property bool leaving
                            width: 0
                            height: 18
                            property real dotY: 5

                            Component.onCompleted: {
                                if (!leaving) dotIn.start();
                            }

                            onLeavingChanged: {
                                if (leaving) {
                                    dotIn.stop();
                                    dotOut.restart();
                                }
                            }

                            Rectangle {
                                id: pwdDot
                                anchors.centerIn: parent
                                width: 7
                                height: 7
                                radius: 4
                                color: Theme.textPrimary
                                scale: 0.0
                                opacity: 0.0
                                transform: Translate { y: dotSlot.dotY }
                            }

                            ParallelAnimation {
                                id: dotIn
                                NumberAnimation {
                                    target: dotSlot
                                    property: "width"
                                    from: 0
                                    to: 14
                                    duration: 140
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                                }
                                NumberAnimation {
                                    target: dotSlot
                                    property: "dotY"
                                    from: 5
                                    to: 0
                                    duration: 150
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                                }
                                NumberAnimation {
                                    target: pwdDot
                                    property: "opacity"
                                    from: 0.0
                                    to: 1.0
                                    duration: 110
                                    easing.type: Easing.OutCubic
                                }
                                SequentialAnimation {
                                    NumberAnimation {
                                        target: pwdDot
                                        property: "scale"
                                        from: 0.0
                                        to: 1.18
                                        duration: 95
                                        easing.type: Easing.OutCubic
                                    }
                                    NumberAnimation {
                                        target: pwdDot
                                        property: "scale"
                                        to: 1.0
                                        duration: 75
                                        easing.type: Easing.OutCubic
                                    }
                                }
                            }

                            ParallelAnimation {
                                id: dotOut
                                onStopped: {
                                    if (dotSlot.leaving) root.pruneDot(dotSlot.uid);
                                }
                                NumberAnimation {
                                    target: dotSlot
                                    property: "width"
                                    to: 0
                                    duration: 120
                                    easing.type: Easing.InCubic
                                }
                                NumberAnimation {
                                    target: dotSlot
                                    property: "dotY"
                                    to: 5
                                    duration: 120
                                    easing.type: Easing.InCubic
                                }
                                NumberAnimation {
                                    target: pwdDot
                                    property: "scale"
                                    to: 0.0
                                    duration: 110
                                    easing.type: Easing.InCubic
                                }
                                NumberAnimation {
                                    target: pwdDot
                                    property: "opacity"
                                    to: 0.0
                                    duration: 95
                                    easing.type: Easing.InCubic
                                }
                            }
                        }
                    }

                    Text {
                        visible: LockService.passwordText.length > 20
                        anchors.verticalCenter: parent.verticalCenter
                        leftPadding: 4
                        text: "+" + (LockService.passwordText.length - 20)
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.Medium
                    }
                }
            }

            // Sleek monochrome 3-dot wave spinner while authenticating
            Row {
                anchors.centerIn: parent
                visible: LockService.authenticating && !LockService.unlocking
                spacing: 6

                Repeater {
                    model: 3
                    delegate: Rectangle {
                        id: waveDot
                        required property int index
                        width: 6
                        height: 6
                        radius: 3
                        color: Theme.textPrimary
                        opacity: 0.45
                        transform: Translate { id: waveShift; y: 0 }

                        SequentialAnimation {
                            running: LockService.authenticating && !LockService.unlocking
                            loops: Animation.Infinite
                            PauseAnimation { duration: waveDot.index * 110 }
                            ParallelAnimation {
                                NumberAnimation { target: waveShift; property: "y"; to: -4; duration: 190; easing.type: Easing.OutSine }
                                NumberAnimation { target: waveDot; property: "opacity"; to: 1.0; duration: 190; easing.type: Easing.OutSine }
                            }
                            ParallelAnimation {
                                NumberAnimation { target: waveShift; property: "y"; to: 0; duration: 190; easing.type: Easing.InSine }
                                NumberAnimation { target: waveDot; property: "opacity"; to: 0.45; duration: 190; easing.type: Easing.InSine }
                            }
                            PauseAnimation { duration: 220 }
                        }
                    }
                }
            }

            // Inline monochrome submit / green check pill (smoothly appears when relevant)
            Rectangle {
                id: actionPill
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                width: 28
                height: 28
                radius: 14
                readonly property bool shown: LockService.passwordText.length > 0 || LockService.unlocking
                opacity: shown ? 1.0 : 0.0
                scale: shown ? (submitMa.pressed ? 0.92 : (submitMa.containsMouse ? 1.06 : 1.0)) : 0.72
                color: LockService.unlocking
                    ? Theme.alpha(Theme.green, 0.24)
                    : (submitMa.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }

                Text {
                    anchors.centerIn: parent
                    text: LockService.unlocking ? Icons.check : "→"
                    color: LockService.unlocking ? Theme.green : Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Bold
                }

                MouseArea {
                    id: submitMa
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: actionPill.shown && !LockService.authenticating && !LockService.unlocking
                    cursorShape: Qt.PointingHandCursor
                    onClicked: LockService.submitPassword()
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
        color: Theme.alpha(Theme.glassPanel, 0.66)
        opacity: root.chromeProg
        transform: Translate { y: (1.0 - root.chromeProg) * 12 }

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
                    scale: prevMa.pressed ? 0.93 : (prevMa.containsMouse ? 1.06 : 1.0)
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
                    scale: playMa.pressed ? 0.93 : (playMa.containsMouse ? 1.06 : 1.0)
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
                    scale: nextMa.pressed ? 0.93 : (nextMa.containsMouse ? 1.06 : 1.0)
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

    // Bottom-right quiet monochrome power actions
    Row {
        anchors.right: parent.right
        anchors.rightMargin: 26
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 26
        spacing: 8
        opacity: root.chromeProg
        transform: Translate { y: (1.0 - root.chromeProg) * 10 }

        Rectangle {
            width: 36
            height: 36
            radius: 18
            color: suspMa.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.glassPanel, 0.58)
            scale: suspMa.pressed ? 0.93 : (suspMa.containsMouse ? 1.06 : 1.0)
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
            color: rebMa.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.glassPanel, 0.58)
            scale: rebMa.pressed ? 0.93 : (rebMa.containsMouse ? 1.06 : 1.0)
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
            color: pwrMa.containsMouse ? Theme.powerHoverBg : Theme.alpha(Theme.glassPanel, 0.58)
            scale: pwrMa.pressed ? 0.93 : (pwrMa.containsMouse ? 1.06 : 1.0)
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
