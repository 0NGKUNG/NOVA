import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "../../config"
import "../../services"

// Independent Overlay Layer positioned ON TOP of TopBar — hosts the flush-top concave-ear NOVA Notch
PanelWindow {
    id: win

    color: "transparent"

    property bool hiddenForFullscreen: false
    property real liquidW: 1.0
    property real liquidH: 1.0
    property bool _readyForLiquid: false

    readonly property real effH: {
        const hR = Math.max(0.0, Math.min(1.0, win.liquidH));
        return Math.max(0.0, (Number(novaIsland.height) || 26) * hR);
    }
    readonly property real effW: {
        const wR = Math.max(0.0, Math.min(1.0, win.liquidW));
        const baseW = Math.max(40, Number(novaIsland.width) || 160);
        const minW = Math.min(baseW, Math.max(36.0, baseW * 0.26));
        return minW + (baseW - minW) * wR;
    }
    readonly property real baseBotR: Math.max(4, Math.min(Number(novaIsland.notchRadius) || 18, win.effW * 0.42))
    readonly property real baseEarW: Math.max(4, Number(novaIsland.notchEarW) || 18)
    readonly property real baseEarH: Math.max(4, Number(novaIsland.notchEarH) || 18)
    readonly property bool useGpuExpanded: win.effH > (win.baseBotR + win.baseEarH)
    readonly property bool questionInputActive: !win.hiddenForFullscreen
        && !IslandState.interactive
        && NovaDaemon.urgentApproval === null
        && NovaDaemon.urgentQuestion !== null
        && IslandState.questionFocused

    Timer {
        id: showDelayTimer
        interval: 24
        repeat: false
        onTriggered: {
            if (!win.hiddenForFullscreen) showAnim.restart();
        }
    }

    // Enter fullscreen: gather width into a glossy liquid bead first, then suck upward into bezel
    ParallelAnimation {
        id: hideAnim
        NumberAnimation {
            target: win
            property: "liquidW"
            to: 0.0
            duration: 220
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.42, 0.0, 0.22, 1.0, 1.0, 1.0]
        }
        SequentialAnimation {
            PauseAnimation { duration: 45 }
            NumberAnimation {
                target: win
                property: "liquidH"
                to: 0.0
                duration: 250
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.42, 0.0, 0.20, 1.0, 1.0, 1.0]
            }
        }
    }

    // Exit fullscreen: swell compact liquid droplet downward first, then bloom outward into full notch
    ParallelAnimation {
        id: showAnim
        NumberAnimation {
            target: win
            property: "liquidH"
            to: 1.0
            duration: 250
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.22, 0.85, 0.25, 1.0, 1.0, 1.0]
        }
        SequentialAnimation {
            PauseAnimation { duration: 55 }
            NumberAnimation {
                target: win
                property: "liquidW"
                to: 1.0
                duration: 300
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.24, 0.88, 0.24, 1.0, 1.0, 1.0]
            }
        }
    }

    onHiddenForFullscreenChanged: {
        if (!win._readyForLiquid) return;
        showDelayTimer.stop();
        if (win.hiddenForFullscreen) {
            showAnim.stop();
            hideAnim.restart();
        } else {
            hideAnim.stop();
            showAnim.restart();
        }
    }

    Component.onCompleted: {
        win._readyForLiquid = true;
        if (win.hiddenForFullscreen) {
            win.liquidW = 0.0;
            win.liquidH = 0.0;
        } else if (IslandState._ready && !IslandState.open) {
            // Returning from fullscreen: mount cleanly at 0px, then play full 120fps droplet bloom
            win.liquidW = 0.0;
            win.liquidH = 0.0;
            showDelayTimer.restart();
        } else {
            win.liquidW = 1.0;
            win.liquidH = 1.0;
        }
        if (win.wantsKeyboardFocus) {
            win.pulseFocusForOpen();
        }
    }

    // Steady OnDemand + HyprlandFocusGrab grants immediate Wayland keyboard focus on open
    // and keeps it without a dropping timer, while clicking outside releases focus naturally.
    // On close, 2-step release (OnDemand + emptyMask for 35ms -> None) avoids Hyprland 0.57's
    // refocusLastWindow() focusing a stale window on an old workspace.
    readonly property bool wantsKeyboardFocus: !win.hiddenForFullscreen && (IslandState.interactive || win.questionInputActive)
    readonly property bool closingFocusRelease: !win.wantsKeyboardFocus && win._focusStage === "ondemand"
    readonly property bool windowActive: !!(backdrop.Window.window && backdrop.Window.window.active)
    readonly property var focusedItem: backdrop.Window.window ? backdrop.Window.window.activeFocusItem : null
    property string _focusStage: wantsKeyboardFocus ? (win.questionInputActive ? "exclusive" : "ondemand") : "none" // "none" | "ondemand" | "exclusive"

    HyprlandFocusGrab {
        id: openFocusGrab
        windows: [ win ]
        active: false
        onCleared: {
            active = false;
        }
    }

    Timer {
        id: grabActivateTimer
        interval: 16
        repeat: false
        onTriggered: {
            if (win.wantsKeyboardFocus && !win.questionInputActive) {
                openFocusGrab.active = true;
            }
        }
    }

    Timer {
        id: refocusAfterGrabTimer
        interval: 32
        repeat: false
        onTriggered: {
            if (win.wantsKeyboardFocus && !win.questionInputActive) {
                novaIsland.refocusActive();
            }
        }
    }

    Timer {
        id: releaseFocusTimer
        interval: 35
        repeat: false
        onTriggered: {
            if (!win.wantsKeyboardFocus) {
                win._focusStage = "none";
            }
        }
    }

    function pulseFocusForOpen() {
        if (!win.wantsKeyboardFocus) return;
        releaseFocusTimer.stop();
        if (win.questionInputActive) {
            grabActivateTimer.stop();
            openFocusGrab.active = false;
            win._focusStage = "exclusive";
        } else {
            win._focusStage = "ondemand";
            openFocusGrab.active = false;
            grabActivateTimer.restart();
        }
    }

    function focusNotch() {
        if (!win.wantsKeyboardFocus) return;
        win.pulseFocusForOpen();
        Qt.callLater(() => novaIsland.refocusActive());
        refocusAfterGrabTimer.restart();
    }

    onWantsKeyboardFocusChanged: {
        if (win.wantsKeyboardFocus) {
            win.pulseFocusForOpen();
        } else {
            grabActivateTimer.stop();
            openFocusGrab.active = false;
            if (win._focusStage !== "none") {
                win._focusStage = "ondemand";
                releaseFocusTimer.restart();
            } else {
                releaseFocusTimer.stop();
            }
        }
    }

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            if (IslandState.interactive && !win.hiddenForFullscreen) {
                win.pulseFocusForOpen();
            }
        }
    }

    WlrLayershell.namespace: "nova-island"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: win._focusStage === "exclusive"
        ? WlrKeyboardFocus.Exclusive
        : (win._focusStage === "ondemand" ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)
    exclusiveZone: -1

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    // Accept input only on the Notch body (clicks outside expanded notch pass through to underlying windows);
    // full backdrop only while answering an urgent Question card; zero mask while hiding or releasing focus
    mask: Region {
        item: (win.hiddenForFullscreen || win.closingFocusRelease)
            ? emptyMask
            : (win.questionInputActive ? backdrop : novaIsland)
    }

    Item {
        id: emptyMask
        width: 0
        height: 0
    }

    Item {
        id: backdrop
        anchors.fill: parent

        MouseArea {
            anchors.fill: parent
            enabled: win.questionInputActive
            onClicked: {
                if (win.questionInputActive) SearchService.yieldQuestionFocus();
            }
        }

        // 1. Compact liquid S-curve Canvas (idle, OSD, fullscreen morph, and S-curve frames <= R+earH)
        Canvas {
            id: compactNotch
            z: 0
            visible: !Config.enableTopBar && !win.useGpuExpanded && win.effH >= 0.25
            antialiasing: true
            y: 0
            anchors.horizontalCenter: novaIsland.horizontalCenter

            property real prevClearX: 0
            property real prevClearW: 0

            width: Math.min(parent.width, 720)
            height: Math.max(48, Math.ceil(win.baseBotR + win.baseEarH + 10))

            function repaintCompact() {
                if (visible) requestPaint();
            }

            Connections {
                target: win
                function onEffWChanged() { compactNotch.repaintCompact(); }
                function onEffHChanged() { compactNotch.repaintCompact(); }
                function onBaseBotRChanged() { compactNotch.repaintCompact(); }
                function onBaseEarWChanged() { compactNotch.repaintCompact(); }
                function onBaseEarHChanged() { compactNotch.repaintCompact(); }
                function onLiquidHChanged() { compactNotch.repaintCompact(); }
            }

            onWidthChanged: { prevClearX = 0; prevClearW = width; repaintCompact(); }
            onHeightChanged: { prevClearX = 0; prevClearW = width; repaintCompact(); }
            onVisibleChanged: { prevClearX = 0; prevClearW = width; repaintCompact(); }
            Component.onCompleted: { prevClearX = 0; prevClearW = width; repaintCompact(); }

            onPaint: {
                const ctx = getContext("2d");
                if (prevClearW > 0) {
                    ctx.clearRect(prevClearX, 0, prevClearW, height);
                } else {
                    ctx.clearRect(0, 0, width, height);
                }

                const H = win.effH;
                if (H < 0.25) {
                    prevClearX = 0;
                    prevClearW = 0;
                    return;
                }

                const hR = Math.max(0.0, Math.min(1.0, win.liquidH));
                const W = win.effW;
                const meniscus = 1.0 + 0.60 * (1.0 - hR);
                const halfW = W / 2;
                const maxEar = Math.max(4, (width - W) / 2 - 4);
                const R = Math.min(win.baseBotR * meniscus, halfW * 0.96);
                const ew = Math.min(win.baseEarW * meniscus, maxEar);
                const eh = Math.min(win.baseEarH * meniscus, maxEar);
                const cx = width / 2;

                const total = R + eh;
                const sMode = H < total;
                const sinT = sMode ? Math.min(0.999, (total - H) / total) : 0;
                const theta = Math.asin(sinT);
                const cosT = Math.cos(theta);
                const phi = Math.PI / 2 - theta;

                const k = (4 / 3) * Math.tan(phi / 4);
                const kW = k * ew;
                const kH = k * eh;
                const kC = k * R;
                const tx = -sinT;
                const ty = cosT;

                const xTop = halfW + ew * cosT;
                const xBot = Math.max(0, halfW - R * cosT);
                const yEarEnd = sMode ? (H * eh / total) : eh;
                const yCornerStart = sMode ? yEarEnd : (H - R);
                const b2Off = Math.min(halfW, xBot + kC * 1.02);

                ctx.beginPath();
                // 1. Top bezel edge
                ctx.moveTo(cx - xTop, 0);
                ctx.lineTo(cx + xTop, 0);
                // 2. Right concave flare
                ctx.bezierCurveTo(
                    cx + xTop - kW * 1.02, 0,
                    cx + halfW - tx * kH, yEarEnd - ty * kH,
                    cx + halfW, yEarEnd
                );
                // 3. Right vertical wall (only when H >= R + eh)
                if (!sMode) ctx.lineTo(cx + halfW, yCornerStart);
                // 4. Bottom-right convex corner
                ctx.bezierCurveTo(
                    cx + halfW + tx * kC, yCornerStart + ty * kC,
                    cx + b2Off, H,
                    cx + xBot, H
                );
                // 5. Bottom flat edge
                ctx.lineTo(cx - xBot, H);
                // 6. Bottom-left convex corner (exact mirror of 4)
                ctx.bezierCurveTo(
                    cx - b2Off, H,
                    cx - halfW - tx * kC, yCornerStart + ty * kC,
                    cx - halfW, yCornerStart
                );
                // 7. Left vertical wall (only when H >= R + eh)
                if (!sMode) ctx.lineTo(cx - halfW, yEarEnd);
                // 8. Left concave flare (exact mirror of 2)
                ctx.bezierCurveTo(
                    cx - halfW + tx * kH, yEarEnd - ty * kH,
                    cx - xTop + kW * 1.02, 0,
                    cx - xTop, 0
                );
                ctx.closePath();

                const c = Theme.glassPanel;
                ctx.fillStyle = "rgba(" + Math.round(c.r * 255) + ", " + Math.round(c.g * 255) + ", " + Math.round(c.b * 255) + ", " + c.a.toFixed(3) + ")";
                ctx.fill();

                prevClearX = Math.max(0, Math.floor(cx - xTop - 4));
                prevClearW = Math.min(width - prevClearX, Math.ceil((xTop + 4) * 2));
            }
        }

        // 2. Locked-120fps GPU expanded panel (native rounded Rectangle + 2 cached tiny concave ear sprites)
        Item {
            id: gpuNotch
            z: 0
            anchors.fill: parent
            visible: !Config.enableTopBar && win.useGpuExpanded

            Rectangle {
                id: gpuBody
                y: 0
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.round(win.effW / 2) * 2
                height: Math.round(win.effH)
                topLeftRadius: 0
                topRightRadius: 0
                bottomLeftRadius: win.baseBotR
                bottomRightRadius: win.baseBotR
                color: Theme.glassPanel
            }

            Canvas {
                id: leftEar
                y: 0
                anchors.right: gpuBody.left
                antialiasing: true
                width: Math.round(win.baseEarW)
                height: Math.round(win.baseEarH)

                onWidthChanged: if (visible) requestPaint()
                onHeightChanged: if (visible) requestPaint()
                onVisibleChanged: if (visible) requestPaint()
                Component.onCompleted: if (visible) requestPaint()

                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    const ew = width;
                    const eh = height;
                    const k = (4 / 3) * Math.tan(Math.PI / 8);

                    ctx.beginPath();
                    ctx.moveTo(ew, 0);
                    ctx.lineTo(0, 0);
                    ctx.bezierCurveTo(
                        k * ew * 1.02, 0,
                        ew, eh - k * eh,
                        ew, eh
                    );
                    ctx.closePath();

                    const c = Theme.glassPanel;
                ctx.fillStyle = "rgba(" + Math.round(c.r * 255) + ", " + Math.round(c.g * 255) + ", " + Math.round(c.b * 255) + ", " + c.a.toFixed(3) + ")";
                    ctx.fill();
                }
            }

            Canvas {
                id: rightEar
                y: 0
                anchors.left: gpuBody.right
                antialiasing: true
                width: Math.round(win.baseEarW)
                height: Math.round(win.baseEarH)

                onWidthChanged: if (visible) requestPaint()
                onHeightChanged: if (visible) requestPaint()
                onVisibleChanged: if (visible) requestPaint()
                Component.onCompleted: if (visible) requestPaint()

                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    const ew = width;
                    const eh = height;
                    const k = (4 / 3) * Math.tan(Math.PI / 8);

                    ctx.beginPath();
                    ctx.moveTo(0, 0);
                    ctx.lineTo(ew, 0);
                    ctx.bezierCurveTo(
                        ew - k * ew * 1.02, 0,
                        0, eh - k * eh,
                        0, eh
                    );
                    ctx.closePath();

                    const c = Theme.glassPanel;
                ctx.fillStyle = "rgba(" + Math.round(c.r * 255) + ", " + Math.round(c.g * 255) + ", " + Math.round(c.b * 255) + ", " + c.a.toFixed(3) + ")";
                    ctx.fill();
                }
            }
        }

        NovaIsland {
            id: novaIsland
            z: 1
            panelWindow: win
            anchors.horizontalCenter: parent.horizontalCenter
            baseTop: Config.barMarginTop
            expanded: IslandState.open
            maxWidth: Math.min(1100, Math.max(420, win.width - 48))
            transformOrigin: Item.Top
            scale: 0.90 + 0.10 * win.liquidW
            opacity: (win.liquidW >= 0.999 && win.liquidH >= 0.999)
                ? 1.0
                : Math.max(0.0, Math.min(1.0, (win.liquidW - 0.52) / 0.42))
            transform: Translate {
                y: -Math.round((1.0 - win.liquidH) * 10)
            }
        }
    }
}
