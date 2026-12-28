import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell.Services.Mpris
import Quickshell.Widgets
import "../../../config"
import "../../../services"

// Adaptive media player card backed by shared LyricsService, MediaArtService, and MediaViz.
// Zero inline subprocesses and zero hardcoded paths.
ClippingRectangle {
    id: mediaCard

    property int targetHeight: 130

    Layout.fillWidth: true
    Layout.minimumHeight: mediaCard.targetHeight
    Layout.preferredHeight: mediaCard.targetHeight
    Layout.maximumHeight: mediaCard.targetHeight
    radius: 13
    color: (mediaCard.pl !== null && mediaCard.hasArt && mediaCard.isMonochromeArt)
        ? Theme.alpha(Theme.textOnAccent, 0.92)
        : Theme.surfaceCard
    Behavior on color { ColorAnimation { duration: 220 } }

    Behavior on Layout.minimumHeight { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    Behavior on Layout.preferredHeight { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    Behavior on Layout.maximumHeight { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

    readonly property bool isUltraCompact: height < 80
    readonly property bool showLyricsArea: height >= 200
    readonly property bool showFullLyrics: height >= 270
    readonly property bool showHeroNoLyrics: showFullLyrics && !LyricsService.fetching && LyricsService.syncedLyrics.length === 0

    // Prefer MediaViz.activePlayer (matches collapsed notch), falling back cleanly
    readonly property var pl: MediaViz.activePlayer
    property bool _directArtFailed: false
    property string _loadedBgUrl: ""
    property string _loadedThumbUrl: ""

    readonly property string directArtUrl: {
        if (!pl) return "";
        const direct = pl.trackArtUrl ? String(pl.trackArtUrl).trim() : "";
        if (direct.length > 0) return direct;
        const meta = pl.metadata;
        if (meta && meta["mpris:artUrl"]) {
            const mArt = String(meta["mpris:artUrl"]).trim();
            if (mArt.length > 0) return mArt;
        }
        return "";
    }
    readonly property string fallbackArtUrl: {
        if (!pl || !pl.metadata) return "";
        return MediaArtService.extractYoutubeFallback(pl.metadata["xesam:url"]);
    }
    readonly property string artUrl: (!mediaCard._directArtFailed && mediaCard.directArtUrl.length > 0)
        ? mediaCard.directArtUrl
        : mediaCard.fallbackArtUrl
    readonly property bool hasArt: artUrl.length > 0
    readonly property string trackIdentityKey: pl
        ? (String(pl.trackTitle || "") + "|" + String(pl.trackArtist || "") + "|" + mediaCard.artUrl)
        : ""
    readonly property string displayArtUrl: (MediaArtService.croppedArtKey === mediaCard.trackIdentityKey && MediaArtService.croppedArtUrl.length > 0)
        ? MediaArtService.croppedArtUrl
        : mediaCard.artUrl

    readonly property real trackPos: (pl && pl.positionSupported) ? Math.max(0, Number(pl.position || 0)) : 0
    readonly property real trackLen: (pl && pl.lengthSupported) ? Math.max(0, Number(pl.length || 0)) : 0
    readonly property bool canSeekNow: !!(pl && pl.canSeek && pl.positionSupported && trackLen > 0)
    readonly property bool isMonochromeArt: MediaViz.isMonochromeArt

    readonly property bool mediaPosActive: IslandState.open
        && IslandState.activeTab === "system"
        && mediaCard.showLyricsArea
        && !DesktopService.fullscreenActive
        && !!(mediaCard.pl && mediaCard.pl.isPlaying)

    Timer {
        id: mediaPosTimer
        interval: 200
        repeat: true
        running: mediaCard.mediaPosActive
        onTriggered: {
            if (mediaCard.pl && mediaCard.pl.positionSupported) {
                mediaCard.pl.positionChanged();
            }
        }
    }

    function _syncTrackMedia() {
        const title = (mediaCard.pl && mediaCard.pl.trackTitle) ? String(mediaCard.pl.trackTitle).trim() : "";
        const artist = (mediaCard.pl && mediaCard.pl.trackArtist) ? String(mediaCard.pl.trackArtist).trim() : "";
        const lyricsKey = title + "|" + artist;
        if (title.length > 0) {
            LyricsService.fetchForTrack(title, artist, mediaCard.trackLen, lyricsKey);
        } else {
            LyricsService.clear();
        }
        MediaArtService.requestCrop(mediaCard.artUrl, mediaCard.trackIdentityKey);
    }

    function snapLyricsToCurrent() {
        if (lyricsView) lyricsView.snapToCurrent();
    }

    onPlChanged: mediaCard._directArtFailed = false
    onDirectArtUrlChanged: mediaCard._directArtFailed = false
    onHasArtChanged: {
        if (!hasArt) {
            mediaCard._loadedBgUrl = "";
            mediaCard._loadedThumbUrl = "";
        }
    }
    onShowLyricsAreaChanged: if (showLyricsArea) snapLyricsToCurrent()
    // Single trigger prevents duplicate crop-art spawns
    onTrackIdentityKeyChanged: Qt.callLater(mediaCard._syncTrackMedia)
    Component.onCompleted: Qt.callLater(mediaCard._syncTrackMedia)

    // Preload uncropped backdrop art into Qt's cache so track swaps and border-crop completion never flash
    Image {
        id: mediaBgPreload
        visible: false
        source: mediaCard.artUrl
        sourceSize.width: 48
        sourceSize.height: 48
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        onStatusChanged: {
            if (status === Image.Ready && String(source).length > 0) {
                mediaCard._loadedBgUrl = String(source);
            } else if (status === Image.Error && !mediaCard._directArtFailed
                && mediaCard.directArtUrl.length > 0 && mediaCard.fallbackArtUrl.length > 0) {
                mediaCard._directArtFailed = true;
            }
        }
    }

    // Gaussian-blurred album-art backdrop (synchronous cache hit -> zero intermediate blank frame)
    Image {
        id: mediaBgImg
        anchors.fill: parent
        visible: false
        source: mediaCard._loadedBgUrl
        sourceSize.width: 48
        sourceSize.height: 48
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        cache: true
    }

    MultiEffect {
        id: bgEffect
        anchors.fill: parent
        anchors.margins: -18
        visible: opacity > 0.01
        source: mediaBgImg
        autoPaddingEnabled: false
        blurEnabled: true
        blur: 1.0
        blurMax: 32
        saturation: 0.48
        brightness: 0.06
        layer.enabled: visible
        layer.smooth: true
        opacity: (mediaCard.hasArt && !mediaCard.isMonochromeArt && mediaCard._loadedBgUrl.length > 0 && mediaBgImg.status === Image.Ready) ? 0.60 : 0.0
        Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
    }

    // Mocha dark gradient veil keeping lyrics crisp on bright covers (synced with bgEffect fade)
    Rectangle {
        anchors.fill: parent
        visible: bgEffect.opacity > 0.01
        opacity: Math.min(1.0, bgEffect.opacity / 0.60)
        gradient: Gradient {
            GradientStop { position: 0.0; color: Theme.alpha(Theme.textOnAccent, 0.34) }
            GradientStop { position: 0.55; color: Theme.alpha(Theme.textOnAccent, 0.41) }
            GradientStop { position: 1.0; color: Theme.alpha(Theme.textOnAccent, 0.54) }
        }
    }

    // Active Player View
    ColumnLayout {
        visible: mediaCard.pl !== null
        anchors.fill: parent
        anchors.margins: mediaCard.isUltraCompact ? 7 : 9
        spacing: mediaCard.isUltraCompact ? 2 : 5

        // Header Row (hidden in 1-cover Hero no-lyrics mode)
        RowLayout {
            visible: !mediaCard.showHeroNoLyrics
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.minimumHeight: 42
            Layout.preferredHeight: 42
            Layout.maximumHeight: 42
            spacing: 9

            ClippingRectangle {
                Layout.minimumWidth: 42
                Layout.preferredWidth: 42
                Layout.maximumWidth: 42
                Layout.minimumHeight: 42
                Layout.preferredHeight: 42
                Layout.maximumHeight: 42
                radius: Theme.radiusLg
                color: Theme.alpha(Theme.textPrimary, 0.13)

                // Preload thumbnail into cache before swapping so crop completion never flashes placeholder
                Image {
                    id: mediaThumbPreload
                    visible: false
                    source: mediaCard.displayArtUrl
                    sourceSize.width: 84
                    sourceSize.height: 84
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    onStatusChanged: {
                        if (status === Image.Ready && String(source).length > 0) {
                            mediaCard._loadedThumbUrl = String(source);
                        } else if (status === Image.Error && !mediaCard._directArtFailed
                            && mediaCard.directArtUrl.length > 0 && mediaCard.fallbackArtUrl.length > 0) {
                            mediaCard._directArtFailed = true;
                        }
                    }
                }

                Image {
                    id: mediaThumbImg
                    anchors.fill: parent
                    visible: opacity > 0.01
                    source: mediaCard._loadedThumbUrl
                    sourceSize.width: 84
                    sourceSize.height: 84
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: false
                    cache: true
                    opacity: (mediaCard.hasArt && mediaCard._loadedThumbUrl.length > 0 && status === Image.Ready) ? 1.0 : 0.0
                    Behavior on opacity { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                }

                Text {
                    anchors.centerIn: parent
                    visible: !mediaCard.hasArt || mediaThumbImg.status !== Image.Ready
                    text: "󰝚"
                    color: Theme.textMuted
                    font.family: Theme.fontIcon
                    font.pixelSize: 20
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.fillHeight: false
                Layout.alignment: Qt.AlignVCenter
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    Rectangle {
                        width: 7
                        height: 7
                        radius: 4
                        color: (mediaCard.pl && mediaCard.pl.isPlaying) ? Theme.green : Theme.textDim
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: (mediaCard.pl && mediaCard.pl.identity) ? String(mediaCard.pl.identity) : "MEDIA"
                        color: (mediaCard.pl && mediaCard.pl.isPlaying) ? Theme.green : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: (mediaCard.pl && mediaCard.pl.trackTitle) ? String(mediaCard.pl.trackTitle) : "Unknown title"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    maximumLineCount: 1
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: (mediaCard.pl && mediaCard.pl.trackArtist) ? String(mediaCard.pl.trackArtist) : "Unknown artist"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    maximumLineCount: 1
                    elide: Text.ElideRight
                }
            }

            // Compact inline controls when lyrics area is collapsed
            Row {
                visible: !mediaCard.showLyricsArea
                Layout.alignment: Qt.AlignVCenter
                spacing: 5

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 26
                    height: 26
                    radius: 13
                    color: prevMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.20) : Theme.alpha(Theme.textPrimary, 0.11)
                    opacity: (mediaCard.pl && mediaCard.pl.canGoPrevious) ? 1.0 : 0.4

                    Text {
                        anchors.centerIn: parent
                        text: "󰒮"
                        color: Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: prevMouse
                        anchors.fill: parent
                        enabled: !!(mediaCard.pl && mediaCard.pl.canGoPrevious)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (mediaCard.pl) mediaCard.pl.previous()
                    }
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 32
                    height: 28
                    radius: 14
                    color: playMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.27) : Theme.alpha(Theme.textPrimary, 0.19)

                    Text {
                        anchors.centerIn: parent
                        text: (mediaCard.pl && mediaCard.pl.isPlaying) ? "󰏤" : "󰐊"
                        color: Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 13
                    }

                    MouseArea {
                        id: playMouse
                        anchors.fill: parent
                        enabled: !!(mediaCard.pl && mediaCard.pl.canTogglePlaying)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!mediaCard.pl) return;
                            if (mediaCard.pl.isPlaying) MediaViz.latchPause();
                            else MediaViz.clearPauseLatch();
                            mediaCard.pl.togglePlaying();
                        }
                    }
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 26
                    height: 26
                    radius: 13
                    color: nextMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.20) : Theme.alpha(Theme.textPrimary, 0.11)
                    opacity: (mediaCard.pl && mediaCard.pl.canGoNext) ? 1.0 : 0.4

                    Text {
                        anchors.centerIn: parent
                        text: "󰒭"
                        color: Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: nextMouse
                        anchors.fill: parent
                        enabled: !!(mediaCard.pl && mediaCard.pl.canGoNext)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (mediaCard.pl) mediaCard.pl.next()
                    }
                }
            }
        }

        // Synced Lyrics / Hero Cover / Loading Stage
        Item {
            visible: mediaCard.showLyricsArea
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            SyncedLyricsView {
                id: lyricsView
                anchors.fill: parent
                anchors.leftMargin: 4
                anchors.rightMargin: 4
                anchors.topMargin: 6
                anchors.bottomMargin: 4
                showFullLyrics: mediaCard.showFullLyrics
                trackPos: mediaCard.trackPos
                canSeek: mediaCard.canSeekNow
                player: mediaCard.pl
            }

            MediaHeroFallback {
                anchors.fill: parent
                showFullLyrics: mediaCard.showFullLyrics
                artUrl: mediaCard.displayArtUrl
                hasArt: mediaCard.hasArt
                title: (mediaCard.pl && mediaCard.pl.trackTitle) ? String(mediaCard.pl.trackTitle) : "Unknown title"
                artist: (mediaCard.pl && mediaCard.pl.trackArtist) ? String(mediaCard.pl.trackArtist) : "Unknown artist"
            }
        }

        // Visualizer Band (hidden in ultra-compact mode)
        MediaVisualizerBand {
            visible: !mediaCard.isUltraCompact
            Layout.fillWidth: true
            Layout.fillHeight: !mediaCard.showLyricsArea
            Layout.preferredHeight: mediaCard.showLyricsArea ? (mediaCard.showFullLyrics ? 42 : 34) : -1
        }

        // Centered playback controls in expanded lyrics mode
        Item {
            visible: mediaCard.showLyricsArea
            Layout.fillWidth: true
            Layout.preferredHeight: 30

            Row {
                anchors.centerIn: parent
                spacing: 14

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28
                    height: 28
                    radius: 14
                    color: bPrevM.containsMouse ? Theme.alpha(Theme.textPrimary, 0.20) : Theme.alpha(Theme.textPrimary, 0.09)
                    opacity: (mediaCard.pl && mediaCard.pl.canGoPrevious) ? 1.0 : 0.4

                    Text {
                        anchors.centerIn: parent
                        text: "󰒮"
                        color: Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: bPrevM
                        anchors.fill: parent
                        enabled: !!(mediaCard.pl && mediaCard.pl.canGoPrevious)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (mediaCard.pl) mediaCard.pl.previous()
                    }
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 34
                    height: 30
                    radius: 15
                    color: bPlayM.containsMouse ? Theme.alpha(Theme.textPrimary, 0.27) : Theme.alpha(Theme.textPrimary, 0.18)

                    Text {
                        anchors.centerIn: parent
                        text: (mediaCard.pl && mediaCard.pl.isPlaying) ? "󰏤" : "󰐊"
                        color: Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 14
                    }

                    MouseArea {
                        id: bPlayM
                        anchors.fill: parent
                        enabled: !!(mediaCard.pl && mediaCard.pl.canTogglePlaying)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!mediaCard.pl) return;
                            if (mediaCard.pl.isPlaying) MediaViz.latchPause();
                            else MediaViz.clearPauseLatch();
                            mediaCard.pl.togglePlaying();
                        }
                    }
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28
                    height: 28
                    radius: 14
                    color: bNextM.containsMouse ? Theme.alpha(Theme.textPrimary, 0.20) : Theme.alpha(Theme.textPrimary, 0.09)
                    opacity: (mediaCard.pl && mediaCard.pl.canGoNext) ? 1.0 : 0.4

                    Text {
                        anchors.centerIn: parent
                        text: "󰒭"
                        color: Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: bNextM
                        anchors.fill: parent
                        enabled: !!(mediaCard.pl && mediaCard.pl.canGoNext)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (mediaCard.pl) mediaCard.pl.next()
                    }
                }
            }
        }
    }

    // Idle Empty Media State
    Column {
        visible: mediaCard.pl === null
        anchors.centerIn: parent
        spacing: 8

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "󰝚"
            color: Theme.alpha(Theme.textPrimary, 0.50)
            font.family: Theme.fontIcon
            font.pixelSize: 28
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Nothing playing"
            color: Theme.textSecondary
            font.family: Theme.fontUI
            font.pixelSize: 12
            font.weight: Font.Medium
        }
    }
}
