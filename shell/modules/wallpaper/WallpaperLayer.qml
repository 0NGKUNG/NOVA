import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../config"
import "../../services"

// Native WlrLayer.Background multi-monitor wallpaper renderer with 320 ms crossfade
// and automatic inactive-texture release to keep GPU/RAM usage lean.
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

    color: Theme.glassPanel

    readonly property string targetUrl: WallpaperService.wallpaperUrl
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

    function applyUrl(nextUrl) {
        if (!nextUrl) {
            imgA.source = "";
            imgB.source = "";
            return;
        }
        const activeImg = win.showA ? imgA : imgB;
        const inactiveImg = win.showA ? imgB : imgA;
        if (String(activeImg.source) === nextUrl) return;
        inactiveImg.source = nextUrl;
        if (inactiveImg.status === Image.Ready) {
            win.showA = !win.showA;
            releaseTimer.restart();
        }
    }

    onTargetUrlChanged: win.applyUrl(win.targetUrl)
    Component.onCompleted: {
        if (win.targetUrl.length > 0) {
            imgA.source = win.targetUrl;
            win.showA = true;
        }
    }

    Timer {
        id: releaseTimer
        interval: 380
        repeat: false
        onTriggered: {
            if (win.showA) imgB.source = "";
            else imgA.source = "";
        }
    }

    Image {
        id: imgA
        anchors.fill: parent
        asynchronous: true
        cache: false
        fillMode: win.targetFillMode
        sourceSize: win.targetSourceSize
        opacity: win.showA ? 1.0 : 0.0
        visible: opacity > 0.005 || String(source).length > 0
        onStatusChanged: {
            if (status === Image.Ready && !win.showA && String(source) === win.targetUrl && win.targetUrl.length > 0) {
                win.showA = true;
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
        opacity: !win.showA ? 1.0 : 0.0
        visible: opacity > 0.005 || String(source).length > 0
        onStatusChanged: {
            if (status === Image.Ready && win.showA && String(source) === win.targetUrl && win.targetUrl.length > 0) {
                win.showA = false;
                releaseTimer.restart();
            }
        }
        Behavior on opacity {
            NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
        }
    }
}
