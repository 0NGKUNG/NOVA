import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../config"
import "../../components"
import "../../services"

// Full-screen lazy-loaded selection scrim for CaptureService (0 MB RAM when idle).
// Lives on WlrLayer.Top directly below NovaIslandWindow (WlrLayer.Overlay) so the
// top-center notch toolbar stays crisp and interactive above the scrim.
// Hints sit discreetly at the bottom edge so the center of the screen stays completely clear.
PanelWindow {
    id: win

    color: "transparent"

    screen: {
        const list = Quickshell.screens;
        const targetName = CaptureService.monName;
        if (targetName) {
            for (let i = 0; i < list.length; i++) {
                if (list[i].name === targetName) return list[i];
            }
        }
        return list.length > 0 ? list[0] : null;
    }

    WlrLayershell.namespace: "nova-capture-overlay"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: focusCtrl.keyboardFocus
    exclusiveZone: -1

    mask: Region {
        item: CaptureService.phase === "picking" ? rootItem : emptyMask
    }

    Item {
        id: emptyMask
        width: 0
        height: 0
    }

    HyprlandFocusController {
        id: focusCtrl
        targetWindow: win
        focusItem: rootItem
        active: CaptureService.phase === "picking"
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    // Drag / resize tracking for Region mode
    property string dragMode: "" // "" | "new" | "move" | "nw" | "ne" | "sw" | "se"
    property real startX: 0
    property real startY: 0
    property real origX: 0
    property real origY: 0
    property real origW: 0
    property real origH: 0

    readonly property color scrimColor: Theme.alpha(Theme.glassPanel, 0.28)
    readonly property color frameColor: Theme.alpha(Theme.textPrimary, 0.68)
    readonly property color handleColor: Theme.alpha(Theme.textPrimary, 0.86)
    readonly property int selX: CaptureService.selX
    readonly property int selY: CaptureService.selY
    readonly property int selW: CaptureService.selW
    readonly property int selH: CaptureService.selH
    readonly property bool hasSel: CaptureService.hasSelection

    function findWindowAt(px, py) {
        const list = CaptureService.visibleWindows || [];
        for (let i = 0; i < list.length; i++) {
            const w = list[i];
            if (!w) continue;
            if (px >= w.x && px <= w.x + w.w && py >= w.y && py <= w.y + w.h) {
                return w;
            }
        }
        return null;
    }

    function hitHandle(px, py) {
        if (!win.hasSel) return "";
        const pad = 10;
        const x0 = win.selX;
        const y0 = win.selY;
        const x1 = x0 + win.selW;
        const y1 = y0 + win.selH;
        if (Math.abs(px - x0) <= pad && Math.abs(py - y0) <= pad) return "nw";
        if (Math.abs(px - x1) <= pad && Math.abs(py - y0) <= pad) return "ne";
        if (Math.abs(px - x0) <= pad && Math.abs(py - y1) <= pad) return "sw";
        if (Math.abs(px - x1) <= pad && Math.abs(py - y1) <= pad) return "se";
        if (px >= x0 && px <= x1 && py >= y0 && py <= y1) return "move";
        return "";
    }

    Shortcut { sequence: "Escape"; onActivated: CaptureService.cancel() }
    Shortcut { sequence: "Return"; onActivated: CaptureService.triggerCapture() }
    Shortcut { sequence: "Enter"; onActivated: CaptureService.triggerCapture() }
    Shortcut { sequence: "1"; onActivated: CaptureService.setTarget("region") }
    Shortcut { sequence: "2"; onActivated: CaptureService.setTarget("window") }
    Shortcut { sequence: "3"; onActivated: CaptureService.setTarget("screen") }
    Shortcut { sequence: "S"; onActivated: CaptureService.setMode("screenshot") }
    Shortcut { sequence: "R"; onActivated: CaptureService.setMode("record") }

    Item {
        id: rootItem
        anchors.fill: parent
        focus: true
        visible: CaptureService.phase === "picking"

        // ---- Region Mode: 4-rect surround scrim leaving selection crystal-clear ----
        Item {
            anchors.fill: parent
            opacity: CaptureService.target === "region" ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

            // Full scrim when no box drawn yet
            Rectangle {
                anchors.fill: parent
                visible: !win.hasSel
                color: win.scrimColor
            }

            // Top band
            Rectangle {
                visible: win.hasSel
                x: 0; y: 0
                width: parent.width
                height: Math.max(0, win.selY)
                color: win.scrimColor
            }
            // Bottom band
            Rectangle {
                visible: win.hasSel
                x: 0; y: win.selY + win.selH
                width: parent.width
                height: Math.max(0, parent.height - (win.selY + win.selH))
                color: win.scrimColor
            }
            // Left band
            Rectangle {
                visible: win.hasSel
                x: 0; y: win.selY
                width: Math.max(0, win.selX)
                height: win.selH
                color: win.scrimColor
            }
            // Right band
            Rectangle {
                visible: win.hasSel
                x: win.selX + win.selW; y: win.selY
                width: Math.max(0, parent.width - (win.selX + win.selW))
                height: win.selH
                color: win.scrimColor
            }

            // Active selection frame + subtle rounded corner handles + size badge
            Rectangle {
                visible: win.hasSel
                x: win.selX
                y: win.selY
                width: win.selW
                height: win.selH
                color: "transparent"
                border.width: 1
                border.color: win.frameColor

                // Even integer rounded corner handles (pure borderless dots)
                Rectangle { width: 8; height: 8; radius: 4; x: -4; y: -4; color: Theme.alpha(Theme.textPrimary, 0.92) }
                Rectangle { width: 8; height: 8; radius: 4; x: parent.width - 4; y: -4; color: Theme.alpha(Theme.textPrimary, 0.92) }
                Rectangle { width: 8; height: 8; radius: 4; x: -4; y: parent.height - 4; color: Theme.alpha(Theme.textPrimary, 0.92) }
                Rectangle { width: 8; height: 8; radius: 4; x: parent.width - 4; y: parent.height - 4; color: Theme.alpha(Theme.textPrimary, 0.92) }

                // Dimension badge (borderless tonal pill, flipped inside if selection touches top edge)
                Rectangle {
                    x: 0
                    y: parent.y >= 28 ? -26 : 6
                    height: 22
                    width: dimTxt.implicitWidth + 14
                    radius: Theme.radiusSm
                    color: Theme.alpha(Theme.glassPanel, 0.90)

                    Text {
                        id: dimTxt
                        anchors.centerIn: parent
                        text: win.selW + " × " + win.selH
                        color: Theme.textPrimary
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }
                }
            }
        }

        // ---- Window Mode: soft rounded hover highlight + click to capture window ----
        Item {
            id: winModeLayer
            anchors.fill: parent
            opacity: CaptureService.target === "window" ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

            property bool _hadHover: false
            Connections {
                target: CaptureService
                function onHoveredWindowChanged() {
                    if (!CaptureService.hoveredWindow) winModeLayer._hadHover = false;
                }
            }

            Rectangle {
                anchors.fill: parent
                color: Theme.alpha(Theme.glassPanel, 0.28)
            }

            Rectangle {
                id: winHighlight
                readonly property var hw: CaptureService.hoveredWindow
                opacity: hw ? 1.0 : 0.0
                visible: opacity > 0.01
                x: hw ? hw.x : x
                y: hw ? hw.y : y
                width: hw ? hw.w : width
                height: hw ? hw.h : height
                radius: Theme.radiusLg
                color: Theme.alpha(Theme.textPrimary, 0.05)
                border.width: 1.5
                border.color: win.frameColor

                onHwChanged: {
                    if (hw && !winModeLayer._hadHover) {
                        winModeLayer._hadHover = true;
                    }
                }

                Behavior on opacity { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                Behavior on x { enabled: winHighlight.opacity > 0.5 && winModeLayer._hadHover; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                Behavior on y { enabled: winHighlight.opacity > 0.5 && winModeLayer._hadHover; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                Behavior on width { enabled: winHighlight.opacity > 0.5 && winModeLayer._hadHover; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                Behavior on height { enabled: winHighlight.opacity > 0.5 && winModeLayer._hadHover; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.margins: 10
                    height: 24
                    width: Math.min(parent.width - 20, winBadgeTxt.implicitWidth + 16)
                    radius: Theme.radiusSm
                    color: Theme.alpha(Theme.glassPanel, 0.90)

                    Text {
                        id: winBadgeTxt
                        anchors.centerIn: parent
                        text: winHighlight.hw ? String(winHighlight.hw.title || winHighlight.hw.appClass || "Window") : ""
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                }
            }
        }

        // ---- Screen Mode: soft inset frame + click anywhere ----
        Item {
            anchors.fill: parent
            opacity: CaptureService.target === "screen" ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

            Rectangle {
                anchors.fill: parent
                anchors.margins: 2
                radius: Theme.radiusSm
                color: Theme.alpha(Theme.textPrimary, 0.03)
                border.width: 1.5
                border.color: Theme.alpha(Theme.textPrimary, 0.48)
            }
        }

        // Context-aware slim flat bottom tip pill (no nested keycap boxes, fades out while dragging)
        Rectangle {
            id: overlayDock
            readonly property bool shown: win.dragMode === ""
            readonly property var dockItems: {
                const actionVerb = CaptureService.mode === "record" ? "Record" : "Capture";
                if (CaptureService.target === "screen") {
                    return [
                        { key: "Click", label: actionVerb + " " + (CaptureService.monName || "screen") },
                        { key: "1–3", label: "Mode" },
                        { key: "Esc", label: "Cancel" }
                    ];
                }
                if (CaptureService.target === "window") {
                    return [
                        { key: "Click", label: actionVerb + " window" },
                        { key: "1–3", label: "Mode" },
                        { key: "Esc", label: "Cancel" }
                    ];
                }
                if (win.hasSel) {
                    return [
                        { key: "Enter", label: actionVerb },
                        { key: "Double-click", label: "Confirm" },
                        { key: "Esc", label: "Cancel" }
                    ];
                }
                return [
                    { key: "Drag", label: "Select" },
                    { key: "Enter", label: "Screen" },
                    { key: "Esc", label: "Cancel" }
                ];
            }

            opacity: shown ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 18
            height: 24
            width: overlayDockRow.implicitWidth + 20
            radius: Theme.radiusPill
            color: Theme.alpha(Theme.glassPanel, 0.88)

            Row {
                id: overlayDockRow
                anchors.centerIn: parent
                spacing: 7

                Repeater {
                    model: overlayDock.dockItems
                    delegate: Row {
                        id: dockEntry
                        required property int index
                        required property var modelData
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            visible: dockEntry.index > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: "·"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: dockEntry.modelData.key
                            color: Theme.textPrimary
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: dockEntry.modelData.label
                            color: Theme.textSubtle
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                        }
                    }
                }
            }
        }

        // Unified mouse handler across all 3 target modes
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: {
                if (CaptureService.target === "region") {
                    if (win.dragMode === "move") return Qt.ClosedHandCursor;
                    if (win.dragMode === "nw" || win.dragMode === "se") return Qt.SizeFDiagCursor;
                    if (win.dragMode === "ne" || win.dragMode === "sw") return Qt.SizeBDiagCursor;
                    return Qt.CrossCursor;
                }
                return Qt.PointingHandCursor;
            }

            onPressed: mouse => {
                if (mouse.button === Qt.RightButton) {
                    CaptureService.cancel();
                    return;
                }
                if (CaptureService.target === "screen") {
                    CaptureService.captureFullScreen();
                    return;
                }
                if (CaptureService.target === "window") {
                    const hit = win.findWindowAt(mouse.x, mouse.y);
                    if (hit) CaptureService.captureWindow(hit);
                    return;
                }
                // Region mode
                const mode = win.hitHandle(mouse.x, mouse.y);
                win.startX = mouse.x;
                win.startY = mouse.y;
                win.origX = win.selX;
                win.origY = win.selY;
                win.origW = win.selW;
                win.origH = win.selH;
                win.dragMode = mode || "new";
                if (win.dragMode === "new") {
                    CaptureService.setSelection(mouse.x, mouse.y, 0, 0);
                }
            }

            onPositionChanged: mouse => {
                if (CaptureService.target === "window") {
                    CaptureService.hoveredWindow = win.findWindowAt(mouse.x, mouse.y);
                    return;
                }
                if (CaptureService.target !== "region" || !win.dragMode) return;
                const dx = mouse.x - win.startX;
                const dy = mouse.y - win.startY;
                if (win.dragMode === "new") {
                    const x0 = Math.min(win.startX, mouse.x);
                    const y0 = Math.min(win.startY, mouse.y);
                    CaptureService.setSelection(x0, y0, Math.abs(dx), Math.abs(dy));
                } else if (win.dragMode === "move") {
                    const nx = Math.max(0, Math.min(width - win.origW, win.origX + dx));
                    const ny = Math.max(0, Math.min(height - win.origH, win.origY + dy));
                    CaptureService.setSelection(nx, ny, win.origW, win.origH);
                } else if (win.dragMode === "se") {
                    CaptureService.setSelection(win.origX, win.origY, Math.max(12, win.origW + dx), Math.max(12, win.origH + dy));
                } else if (win.dragMode === "sw") {
                    const nx = Math.min(win.origX + win.origW - 12, win.origX + dx);
                    CaptureService.setSelection(nx, win.origY, (win.origX + win.origW) - nx, Math.max(12, win.origH + dy));
                } else if (win.dragMode === "ne") {
                    const ny = Math.min(win.origY + win.origH - 12, win.origY + dy);
                    CaptureService.setSelection(win.origX, ny, Math.max(12, win.origW + dx), (win.origY + win.origH) - ny);
                } else if (win.dragMode === "nw") {
                    const nx = Math.min(win.origX + win.origW - 12, win.origX + dx);
                    const ny = Math.min(win.origY + win.origH - 12, win.origY + dy);
                    CaptureService.setSelection(nx, ny, (win.origX + win.origW) - nx, (win.origY + win.origH) - ny);
                }
            }

            onReleased: {
                win.dragMode = "";
            }

            onDoubleClicked: mouse => {
                if (mouse.button !== Qt.LeftButton) return;
                if (CaptureService.target === "region" && win.hasSel
                    && mouse.x >= win.selX && mouse.x <= win.selX + win.selW
                    && mouse.y >= win.selY && mouse.y <= win.selY + win.selH) {
                    CaptureService.triggerCapture();
                }
            }
        }
    }
}
