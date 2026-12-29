import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../config"
import "../../services"

// Native WlrLayer.Background multi-monitor wallpaper renderer with 320 ms crossfade,
// Solid Black mode, live preview support, and automatic inactive-texture release.
PanelWindow {
    id: win

    WlrLayershell.namespace: "nova-wallpaper"
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    readonly property string targetUrl: WallpaperService.effectiveUrl
    readonly property bool isSolidBlack: WallpaperService.effectiveSolidBlack
    readonly property int targetFillMode: {
        const m = WallpaperService.fitMode;
        if (m === "contain") return Image.PreserveAspectFit;
        if (m === "fill") return Image.Stretch;
        return Image.PreserveAspectCrop;
    }
    readonly property size targetSourceSize: Qt.size(
        Math.max(1, Math.round(win.width * (win.screen ? win.screen.devicePixelRatio : 1))),
        Math.max(1, Math.round(win.height * (win.screen ? win.screen.devicePixelRatio : 1)))
    )

    property bool showA: true
    property bool hasImage: false

    color: win.isSolidBlack ? Theme.wallpaperBlack : Theme.glassPanel
    Behavior on color {
        ColorAnimation { duration: 280; easing.type: Easing.OutCubic }
    }

    function applyState() {
        const nextUrl = win.isSolidBlack ? "" : win.targetUrl;
        if (!nextUrl) {
            win.hasImage = false;
            releaseTimer.restart();
            return;
        }
        const activeImg = win.showA ? imgA : imgB;
        const inactiveImg = win.showA ? imgB : imgA;
        if (String(activeImg.source) === nextUrl && activeImg.status === Image.Ready) {
            win.hasImage = true;
            releaseTimer.restart();
            return;
        }
        inactiveImg.source = nextUrl;
        if (inactiveImg.status === Image.Ready) {
            win.showA = !win.showA;
            win.hasImage = true;
            releaseTimer.restart();
        }
    }

    onTargetUrlChanged: win.applyState()
    onIsSolidBlackChanged: win.applyState()
    Component.onCompleted: {
        if (!win.isSolidBlack && win.targetUrl.length > 0) {
            imgA.source = win.targetUrl;
            win.showA = true;
            win.hasImage = true;
        }
    }

    Timer {
        id: releaseTimer
        interval: 380
        repeat: false
        onTriggered: {
            if (!win.hasImage) {
                imgA.source = "";
                imgB.source = "";
            } else if (win.showA) {
                imgB.source = "";
            } else {
                imgA.source = "";
            }
        }
    }

    Image {
        id: imgA
        anchors.fill: parent
        asynchronous: true
        cache: false
        fillMode: win.targetFillMode
        sourceSize: win.targetSourceSize
        opacity: (win.hasImage && win.showA) ? 1.0 : 0.0
        visible: opacity > 0.005 || String(source).length > 0
        onStatusChanged: {
            if (status === Image.Ready && !win.isSolidBlack && String(source) === win.targetUrl && win.targetUrl.length > 0) {
                win.showA = true;
                win.hasImage = true;
                releaseTimer.restart();
            }
        }
        Behavior on opacity {
            NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
        }
    }

    Image {
        id: imgB
        anchors.fill: parent
        asynchronous: true
        cache: false
        fillMode: win.targetFillMode
        sourceSize: win.targetSourceSize
        opacity: (win.hasImage && !win.showA) ? 1.0 : 0.0
        visible: opacity > 0.005 || String(source).length > 0
        onStatusChanged: {
            if (status === Image.Ready && !win.isSolidBlack && String(source) === win.targetUrl && win.targetUrl.length > 0) {
                win.showA = false;
                win.hasImage = true;
                releaseTimer.restart();
            }
        }
        Behavior on opacity {
            NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
        }
    }
}
