import QtQuick
import QtQuick.Effects
import "../../../config"
import "../../../services"

// Apple-Music-style centered scrolling synced lyrics view backed by LyricsService.displayLyrics.
Item {
    id: stage

    property bool showFullLyrics: false
    property real trackPos: 0.0
    property bool canSeek: false
    property var player: null

    readonly property var displayLyrics: LyricsService.displayLyrics
    readonly property bool showing: LyricsService.syncedLyrics.length > 0
    readonly property int currentLyricIndex: {
        const list = stage.displayLyrics;
        if (!list || list.length === 0) return -1;
        const pos = stage.trackPos;
        let idx = 0;
        // Small 0.12s lead matches the midpoint of the 240ms glide so each line lands on the beat
        for (let i = 0; i < list.length; i++) {
            if (list[i].t <= pos + 0.12) idx = i;
            else break;
        }
        return idx;
    }

    function snapToCurrent() {
        lyricResyncTimer.stop();
        lyricsList.userScrolling = false;
        lyricsList._needsSnap = true;
        lyricsList.currentIndex = Qt.binding(() => stage.currentLyricIndex);
        Qt.callLater(lyricsList.performPendingSnap);
    }

    onDisplayLyricsChanged: snapToCurrent()

    opacity: stage.showing ? 1.0 : 0.0
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

    // Vertical alpha mask fading top & bottom edges seamlessly into the blurred backdrop
    Item {
        id: lyricsFadeMask
        anchors.fill: lyricsList
        visible: false
        layer.enabled: stage.visible
        layer.smooth: true

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.00; color: "transparent" }
                GradientStop { position: stage.showFullLyrics ? 0.20 : 0.26; color: Theme.textWhite }
                GradientStop { position: stage.showFullLyrics ? 0.80 : 0.74; color: Theme.textWhite }
                GradientStop { position: 1.00; color: "transparent" }
            }
        }
    }

    ListView {
        id: lyricsList
        property bool userScrolling: false
        property bool _snapping: false
        property bool _needsSnap: true
        anchors.fill: parent
        clip: true
        layer.enabled: stage.visible && stage.showing
        layer.smooth: true
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: lyricsFadeMask
            maskThresholdMin: 0.0
            maskSpreadAtMin: 1.0
            maskThresholdMax: 1.0
            maskSpreadAtMax: 0.0
        }
        interactive: true
        boundsBehavior: Flickable.StopAtBounds
        spacing: stage.showFullLyrics ? 10 : 5
        model: stage.displayLyrics
        currentIndex: stage.currentLyricIndex
        highlightFollowsCurrentItem: !userScrolling
        highlightRangeMode: userScrolling ? ListView.NoHighlightRange : ListView.StrictlyEnforceRange
        preferredHighlightBegin: Math.round(height * 0.42)
        preferredHighlightEnd: Math.round(height * 0.58)
        highlightMoveDuration: _snapping ? 0 : 240
        highlightMoveVelocity: -1

        topMargin: Math.round(height * 0.44)
        bottomMargin: Math.round(height * 0.44)

        function enterUserScroll() {
            if (!userScrolling) {
                userScrolling = true;
                currentIndex = -1;
            }
            lyricResyncTimer.restart();
        }

        function performPendingSnap() {
            if (!_needsSnap || !visible || height <= 0 || count <= 0) return;
            const idx = stage.currentLyricIndex;
            if (idx < 0 || idx >= count) return;
            _needsSnap = false;
            _snapping = true;
            userScrolling = false;
            currentIndex = Qt.binding(() => stage.currentLyricIndex);
            positionViewAtIndex(idx, ListView.Center);
            Qt.callLater(() => {
                if (visible && height > 0 && idx < count) {
                    positionViewAtIndex(idx, ListView.Center);
                }
                _snapping = false;
            });
        }

        onVisibleChanged: {
            if (visible && _needsSnap) Qt.callLater(performPendingSnap);
        }
        onHeightChanged: {
            if (visible && height > 0 && _needsSnap) Qt.callLater(performPendingSnap);
        }
        onCountChanged: {
            if (visible && height > 0 && count > 0 && _needsSnap) Qt.callLater(performPendingSnap);
        }

        onMovementStarted: enterUserScroll()
        onMovementEnded: lyricResyncTimer.restart()
        onDraggingChanged: {
            if (dragging) enterUserScroll();
            else if (userScrolling) lyricResyncTimer.restart();
        }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            blocking: false
            onWheel: (event) => {
                event.accepted = false;
                lyricsList.enterUserScroll();
            }
        }

        Timer {
            id: lyricResyncTimer
            interval: 3500
            repeat: false
            onTriggered: {
                if (lyricsList.dragging || lyricsList.flicking) {
                    lyricResyncTimer.restart();
                    return;
                }
                lyricsList.userScrolling = false;
                lyricsList.currentIndex = Qt.binding(() => stage.currentLyricIndex);
            }
        }

        delegate: Item {
            id: lLine
            required property var modelData
            required property int index
            readonly property bool isCurrent: stage.currentLyricIndex >= 0 && index === stage.currentLyricIndex
            readonly property int dist: Math.abs(index - Math.max(0, stage.currentLyricIndex))
            width: lyricsList.width
            height: lLineTxt.implicitHeight + 2

            Text {
                id: lLineTxt
                anchors.centerIn: parent
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                transformOrigin: Item.Center
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                lineHeight: 1.18
                elide: Text.ElideRight
                text: String((lLine.modelData && lLine.modelData.text) || "")
                color: lLine.isCurrent ? Theme.textPrimary : Theme.textStrong
                font.family: Theme.fontUI
                font.pixelSize: stage.showFullLyrics ? 15 : 13
                font.weight: Font.DemiBold
                scale: lLine.isCurrent ? 1.0 : (lyricsList.userScrolling ? 0.90 : (lLine.dist === 1 ? 0.86 : 0.80))
                opacity: lLine.isCurrent
                    ? 1.0
                    : (lyricsList.userScrolling
                        ? 0.62
                        : (lLine.dist === 1 ? 0.44 : (lLine.dist === 2 ? 0.16 : 0.0)))

                Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 220; easing.type: Easing.OutCubic } }
            }

            MouseArea {
                anchors.fill: parent
                enabled: stage.canSeek
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (stage.player && lLine.modelData) {
                        lyricResyncTimer.stop();
                        lyricsList.userScrolling = false;
                        lyricsList.currentIndex = Qt.binding(() => stage.currentLyricIndex);
                        stage.player.position = Math.max(0, Number(lLine.modelData.t || 0));
                    }
                }
            }
        }
    }
}
