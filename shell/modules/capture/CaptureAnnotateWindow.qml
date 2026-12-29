import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../config"
import "../../components"
import "../../services"

// NOVA Native Screenshot Annotator (replaces external satty/swappy).
// Supports Arrow, Box, Pen, Highlighter, irreversible Mosaic Blur, and inline Text,
// with Undo/Redo, Save & Copy, and Ask NOVA Chat integration. Zero hardcoded hex, zero Process calls.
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

    WlrLayershell.namespace: "nova-capture-annotate"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: focusCtrl.keyboardFocus
    exclusiveZone: -1

    HyprlandFocusController {
        id: focusCtrl
        targetWindow: win
        active: CaptureService.annotating
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    property string tool: "arrow" // "arrow" | "box" | "pen" | "highlighter" | "blur" | "text"
    property int colorIdx: 0
    property int sizeIdx: 1
    readonly property var swatches: [Theme.red, Theme.peach, Theme.yellow, Theme.blue, Theme.textPrimary]
    readonly property var strokeSizes: [2.5, 4.5, 8.0]
    readonly property var dotSizes: [4, 6, 10]
    readonly property color activeColor: swatches[colorIdx] || Theme.red
    readonly property real activeSize: strokeSizes[sizeIdx] || 4.5
    property string hoveredTip: ""

    property var shapes: []
    property var redoStack: []
    property var draftShape: null
    property bool drawing: false
    property bool exporting: false

    // Inline text tool state
    property bool typingText: false
    property real textNormX: 0
    property real textNormY: 0

    // Sample pixel buffer for true irreversible mosaic blur (lazily loaded only when Blur tool is selected)
    property bool sampleRequested: false
    property var samplePixels: null
    property int sampleW: 0
    property int sampleH: 0

    onToolChanged: {
        if (tool === "blur") win.sampleRequested = true;
    }

    // Prefer known dimensions from CaptureService so stage lays out at exact size on frame 0
    readonly property real srcW: Math.max(1, CaptureService.annotateWidth > 0 ? CaptureService.annotateWidth : (baseImg.sourceSize.width || 1280))
    readonly property real srcH: Math.max(1, CaptureService.annotateHeight > 0 ? CaptureService.annotateHeight : (baseImg.sourceSize.height || 720))
    readonly property real availW: Math.max(160, win.width - 80)
    readonly property real availH: Math.max(160, win.height - 112)
    readonly property real fitScale: Math.min(availW / srcW, availH / srcH, 1.0)
    readonly property int stageW: Math.max(64, Math.round(srcW * fitScale))
    readonly property int stageH: Math.max(64, Math.round(srcH * fitScale))

    function toolIndex(t) {
        if (t === "box") return 1;
        if (t === "pen") return 2;
        if (t === "highlighter") return 3;
        if (t === "blur") return 4;
        if (t === "text") return 5;
        return 0;
    }

    function toolLabel(t) {
        if (t === "box") return "Box";
        if (t === "pen") return "Pen";
        if (t === "highlighter") return "Highlighter";
        if (t === "blur") return "Blur";
        if (t === "text") return "Text";
        return "Arrow";
    }

    function commitPendingText() {
        if (!win.typingText) return;
        const txt = String(textEditor.text || "").trim();
        win.typingText = false;
        textEditor.text = "";
        if (txt.length > 0) {
            win.pushShape({
                kind: "text",
                x: win.textNormX,
                y: win.textNormY,
                text: txt,
                color: String(win.activeColor),
                size: win.activeSize
            });
        }
    }

    function pushShape(s) {
        const next = win.shapes.slice();
        next.push(s);
        win.shapes = next;
        win.redoStack = [];
        drawCanvas.requestPaint();
    }

    function undo() {
        if (win.shapes.length === 0) return;
        const next = win.shapes.slice();
        const popped = next.pop();
        const r = win.redoStack.slice();
        r.push(popped);
        win.shapes = next;
        win.redoStack = r;
        drawCanvas.requestPaint();
    }

    function redo() {
        if (win.redoStack.length === 0) return;
        const r = win.redoStack.slice();
        const popped = r.pop();
        const next = win.shapes.slice();
        next.push(popped);
        win.redoStack = r;
        win.shapes = next;
        drawCanvas.requestPaint();
    }

    function clearAll() {
        win.commitPendingText();
        if (win.shapes.length === 0) return;
        win.shapes = [];
        win.redoStack = [];
        drawCanvas.requestPaint();
    }

    function exportAndFinish(askNova) {
        if (win.exporting) return;
        win.commitPendingText();
        win.exporting = true;
        drawCanvas.requestPaint();

        const maxDim = 2880;
        const scale = Math.min(1.0, maxDim / Math.max(win.srcW, win.srcH));
        const outW = Math.max(1, Math.round(win.srcW * scale));
        const outH = Math.max(1, Math.round(win.srcH * scale));
        const outPath = CaptureService.makeAnnotatedOutputPath(CaptureService.annotatePath);

        Qt.callLater(() => {
            const ok = captureStage.grabToImage(res => {
                if (res && res.saveToFile(outPath)) {
                    CaptureService.finishAnnotation(outPath, outW, outH, askNova);
                } else {
                    console.warn("[NOVA Annotate] Failed saving annotated PNG");
                    win.exporting = false;
                }
            }, Qt.size(outW, outH));
            if (!ok) {
                console.warn("[NOVA Annotate] grabToImage returned false");
                win.exporting = false;
            }
        });
    }

    // Keyboard shortcuts disabled while typing inside inline TextInput
    Shortcut { enabled: !win.typingText; sequence: "Escape"; onActivated: CaptureService.closeAnnotator() }
    Shortcut { enabled: !win.typingText; sequence: "1"; onActivated: win.tool = "arrow" }
    Shortcut { enabled: !win.typingText; sequence: "2"; onActivated: win.tool = "box" }
    Shortcut { enabled: !win.typingText; sequence: "3"; onActivated: win.tool = "pen" }
    Shortcut { enabled: !win.typingText; sequence: "4"; onActivated: win.tool = "highlighter" }
    Shortcut { enabled: !win.typingText; sequence: "5"; onActivated: win.tool = "blur" }
    Shortcut { enabled: !win.typingText; sequence: "6"; onActivated: win.tool = "text" }
    Shortcut { enabled: !win.typingText; sequence: "["; onActivated: win.sizeIdx = Math.max(0, win.sizeIdx - 1) }
    Shortcut { enabled: !win.typingText; sequence: "]"; onActivated: win.sizeIdx = Math.min(win.strokeSizes.length - 1, win.sizeIdx + 1) }
    Shortcut { sequence: "Ctrl+Z"; onActivated: win.undo() }
    Shortcut { sequence: "Ctrl+Y"; onActivated: win.redo() }
    Shortcut { sequence: "Ctrl+Shift+Z"; onActivated: win.redo() }
    Shortcut { sequence: "Ctrl+S"; onActivated: win.exportAndFinish(false) }

    // Lazy downsampled pixel sampler for mosaic blur (0 ms / 0 KB cost until Blur tool is selected)
    Loader {
        id: sampleLoader
        active: win.sampleRequested

        sourceComponent: Canvas {
            id: sampleCanvas
            visible: false
            width: 1
            height: 1
            readonly property string imgUrl: CaptureService.annotatePath.length > 0
                ? ("file://" + CaptureService.annotatePath)
                : ""

            Component.onCompleted: {
                if (imgUrl.length > 0) loadImage(imgUrl);
            }
            onImgUrlChanged: {
                if (imgUrl.length > 0) loadImage(imgUrl);
            }
            onImageLoaded: {
                const s = Math.min(1.0, 180.0 / Math.max(1, win.srcW));
                const sw = Math.max(16, Math.round(win.srcW * s));
                const sh = Math.max(16, Math.round(win.srcH * s));
                sampleCanvas.width = sw;
                sampleCanvas.height = sh;
                requestPaint();
            }
            onPaint: {
                if (imgUrl.length === 0 || !isImageLoaded(imgUrl)) return;
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                try {
                    ctx.drawImage(imgUrl, 0, 0, width, height);
                    const idata = ctx.getImageData(0, 0, width, height);
                    if (idata && idata.data && idata.data.length > 0) {
                        win.samplePixels = idata.data;
                        win.sampleW = width;
                        win.sampleH = height;
                        drawCanvas.requestPaint();
                    }
                } catch (e) {
                    win.samplePixels = null;
                }
            }
        }
    }

    // Lightweight container (no full-screen scale transform; individual elements animate cleanly)
    Item {
        id: rootContent
        anchors.fill: parent

        ParallelAnimation {
            id: chromeEnterAnim
            NumberAnimation { target: backdrop; property: "opacity"; to: 1.0; duration: 110; easing.type: Easing.OutCubic }
            NumberAnimation { target: toolbar; property: "opacity"; to: 1.0; duration: 140; easing.type: Easing.OutCubic }
            NumberAnimation { target: toolbar; property: "anchors.topMargin"; from: 6; to: 14; duration: 140; easing.type: Easing.OutCubic }
            NumberAnimation { target: bottomDock; property: "opacity"; to: 1.0; duration: 120; easing.type: Easing.OutCubic }
        }

        ParallelAnimation {
            id: stageEnterAnim
            NumberAnimation { target: captureStage; property: "opacity"; to: 1.0; duration: 140; easing.type: Easing.OutCubic }
            NumberAnimation { target: captureStage; property: "scale"; to: 1.0; duration: 140; easing.type: Easing.OutCubic }
        }

        Component.onCompleted: {
            chromeEnterAnim.start();
            if (baseImg.status === Image.Ready) stageEnterAnim.start();
        }

        // Dark backdrop
        Rectangle {
            id: backdrop
            anchors.fill: parent
            opacity: 0.0
            color: Theme.alpha(Theme.glassPanel, 0.86)
        }

        // ---- Top Floating Frosted Toolbar (flat borderless controls, zero nested tray boxes) ----
        Rectangle {
            id: toolbar
            z: 10
            opacity: 0.0
            anchors.top: parent.top
            anchors.topMargin: 14
            anchors.horizontalCenter: parent.horizontalCenter
            height: 38
            width: Math.min(parent.width - 32, toolBarRow.implicitWidth + 16)
            radius: Theme.radiusLg
            color: Theme.alpha(Theme.glassPanel, 0.94)

            Row {
                id: toolBarRow
                anchors.centerIn: parent
                spacing: 8

                // Section 1: Flat icon-only tools with sliding highlight pill
                Item {
                    id: toolGroup
                    anchors.verticalCenter: parent.verticalCenter
                    height: 26
                    width: toolRow.implicitWidth

                    readonly property int activeIdx: win.toolIndex(win.tool)
                    readonly property Item activeItem: toolRepeater.count > activeIdx ? toolRepeater.itemAt(activeIdx) : null
                    readonly property bool sliderReady: activeItem !== null && toolSlider.width > 0

                    Rectangle {
                        id: toolSlider
                        z: 0
                        y: 0
                        height: 26
                        radius: Theme.radiusSm
                        color: Theme.islandPillHover
                        x: toolGroup.activeItem ? toolGroup.activeItem.x : 0
                        width: toolGroup.activeItem ? toolGroup.activeItem.width : 0
                        visible: width > 0

                        Behavior on x {
                            enabled: toolGroup.sliderReady
                            NumberAnimation { duration: 170; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
                        }
                        Behavior on width {
                            enabled: toolGroup.sliderReady
                            NumberAnimation { duration: 170; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
                        }
                    }

                    Row {
                        id: toolRow
                        z: 1
                        anchors.centerIn: parent
                        spacing: 2

                        Repeater {
                            id: toolRepeater
                            model: [
                                { id: "arrow",       icon: "󰁔", tip: "Arrow  ·  1" },
                                { id: "box",         icon: "󰄱", tip: "Box  ·  2" },
                                { id: "pen",         icon: "󰏫", tip: "Pen  ·  3" },
                                { id: "highlighter", icon: "󰸱", tip: "Highlighter  ·  4" },
                                { id: "blur",        icon: "󰗲", tip: "Blur  ·  5" },
                                { id: "text",        icon: "󰗴", tip: "Text  ·  6" }
                            ]

                            delegate: Rectangle {
                                id: tBtn
                                required property var modelData
                                readonly property bool active: win.tool === tBtn.modelData.id
                                height: 26
                                width: 28
                                radius: Theme.radiusSm
                                color: (!active && tMa.containsMouse) ? Theme.glassPillHover : "transparent"
                                Behavior on color { ColorAnimation { duration: 110 } }

                                Text {
                                    anchors.centerIn: parent
                                    text: tBtn.modelData.icon
                                    color: tBtn.active ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 13
                                    Behavior on color { ColorAnimation { duration: 130 } }
                                }

                                MouseArea {
                                    id: tMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onEntered: win.hoveredTip = tBtn.modelData.tip
                                    onExited: { if (win.hoveredTip === tBtn.modelData.tip) win.hoveredTip = ""; }
                                    onClicked: {
                                        win.commitPendingText();
                                        win.tool = tBtn.modelData.id;
                                    }
                                }
                            }
                        }
                    }
                }

                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 1; height: 14; color: Theme.alpha(Theme.textPrimary, 0.14) }

                // Section 2: 5 concentric color swatches (exact even integer pixel alignment)
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3

                    Repeater {
                        model: win.swatches.length
                        delegate: Item {
                            id: swItem
                            required property int index
                            readonly property bool active: win.colorIdx === swItem.index
                            width: 22
                            height: 22

                            // Outer selection ring (20x20, 2px stroke -> exact 2px gap around 12x12 dot)
                            Rectangle {
                                anchors.centerIn: parent
                                width: 20
                                height: 20
                                radius: 10
                                color: "transparent"
                                border.width: 2
                                border.color: Theme.alpha(Theme.textPrimary, 0.85)
                                opacity: swItem.active ? 1.0 : 0.0
                                scale: swItem.active ? 1.0 : 0.84
                                Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                            }

                            // Inner color dot (12x12 even integer diameter, centered cleanly)
                            Rectangle {
                                anchors.centerIn: parent
                                width: 12
                                height: 12
                                radius: 6
                                color: win.swatches[swItem.index]
                                scale: swItem.active ? 1.0 : (swMa.containsMouse ? 1.15 : 1.0)
                                Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                            }

                            MouseArea {
                                id: swMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: win.colorIdx = swItem.index
                            }
                        }
                    }
                }

                // Flat visual stroke-thickness dots with sliding pill
                Item {
                    id: sizeGroup
                    anchors.verticalCenter: parent.verticalCenter
                    height: 26
                    width: sizeRow.implicitWidth

                    readonly property Item activeItem: sizeRepeater.count > win.sizeIdx ? sizeRepeater.itemAt(win.sizeIdx) : null
                    readonly property bool sliderReady: activeItem !== null && sizeSlider.width > 0

                    Rectangle {
                        id: sizeSlider
                        z: 0
                        y: 0
                        height: 26
                        radius: Theme.radiusSm
                        color: Theme.islandPillHover
                        x: sizeGroup.activeItem ? sizeGroup.activeItem.x : 0
                        width: sizeGroup.activeItem ? sizeGroup.activeItem.width : 0
                        visible: width > 0

                        Behavior on x {
                            enabled: sizeGroup.sliderReady
                            NumberAnimation { duration: 170; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
                        }
                        Behavior on width {
                            enabled: sizeGroup.sliderReady
                            NumberAnimation { duration: 170; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
                        }
                    }

                    Row {
                        id: sizeRow
                        z: 1
                        anchors.centerIn: parent
                        spacing: 2

                        Repeater {
                            id: sizeRepeater
                            model: win.dotSizes.length
                            delegate: Rectangle {
                                id: sBtn
                                required property int index
                                readonly property bool active: win.sizeIdx === sBtn.index
                                width: 22
                                height: 26
                                radius: Theme.radiusSm
                                color: (!active && sMa.containsMouse) ? Theme.glassPillHover : "transparent"
                                Behavior on color { ColorAnimation { duration: 100 } }

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: win.dotSizes[sBtn.index]
                                    height: win.dotSizes[sBtn.index]
                                    radius: win.dotSizes[sBtn.index] * 0.5
                                    color: sBtn.active ? Theme.textPrimary : Theme.textSecondary
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                }
                                MouseArea {
                                    id: sMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.sizeIdx = sBtn.index
                                }
                            }
                        }
                    }
                }

                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 1; height: 14; color: Theme.alpha(Theme.textPrimary, 0.14) }

                // Section 3: Flat History controls (Undo / Redo / Clear directly on toolbar)
                Row {
                    id: histRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Rectangle {
                        width: 26; height: 26; radius: Theme.radiusSm
                        opacity: win.shapes.length > 0 ? 1.0 : 0.35
                        scale: undoMa.pressed && win.shapes.length > 0 ? 0.94 : 1.0
                        color: undoMa.containsMouse && win.shapes.length > 0 ? Theme.glassPillHover : "transparent"
                        Behavior on color { ColorAnimation { duration: 100 } }
                        Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }
                        Text { anchors.centerIn: parent; text: "󰕌"; color: Theme.textPrimary; font.family: Theme.fontIcon; font.pixelSize: 13 }
                        MouseArea {
                            id: undoMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onEntered: win.hoveredTip = "Undo  ·  Ctrl+Z"
                            onExited: { if (win.hoveredTip === "Undo  ·  Ctrl+Z") win.hoveredTip = ""; }
                            onClicked: win.undo()
                        }
                    }

                    Rectangle {
                        width: 26; height: 26; radius: Theme.radiusSm
                        opacity: win.redoStack.length > 0 ? 1.0 : 0.35
                        scale: redoMa.pressed && win.redoStack.length > 0 ? 0.94 : 1.0
                        color: redoMa.containsMouse && win.redoStack.length > 0 ? Theme.glassPillHover : "transparent"
                        Behavior on color { ColorAnimation { duration: 100 } }
                        Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }
                        Text { anchors.centerIn: parent; text: "󰑎"; color: Theme.textPrimary; font.family: Theme.fontIcon; font.pixelSize: 13 }
                        MouseArea {
                            id: redoMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onEntered: win.hoveredTip = "Redo  ·  Ctrl+Y"
                            onExited: { if (win.hoveredTip === "Redo  ·  Ctrl+Y") win.hoveredTip = ""; }
                            onClicked: win.redo()
                        }
                    }

                    Rectangle {
                        width: 26; height: 26; radius: Theme.radiusSm
                        opacity: win.shapes.length > 0 ? 1.0 : 0.35
                        scale: clrMa.pressed && win.shapes.length > 0 ? 0.94 : 1.0
                        color: clrMa.containsMouse && win.shapes.length > 0 ? Theme.dangerTint : "transparent"
                        Behavior on color { ColorAnimation { duration: 100 } }
                        Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }
                        Text { anchors.centerIn: parent; text: "󰩹"; color: clrMa.containsMouse && win.shapes.length > 0 ? Theme.red : Theme.textSecondary; font.family: Theme.fontIcon; font.pixelSize: 13 }
                        MouseArea {
                            id: clrMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onEntered: win.hoveredTip = "Clear all"
                            onExited: { if (win.hoveredTip === "Clear all") win.hoveredTip = ""; }
                            onClicked: win.clearAll()
                        }
                    }
                }

                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 1; height: 14; color: Theme.alpha(Theme.textPrimary, 0.14) }

                // Section 4: Save & Copy (primary) | Ask (secondary) | Close
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 5

                    Rectangle {
                        height: 26
                        width: saveRow.implicitWidth + 16
                        radius: Theme.radiusSm
                        color: saveMa.containsMouse ? Theme.textPrimary : Theme.alpha(Theme.textPrimary, 0.90)
                        opacity: win.exporting ? 0.65 : 1.0
                        scale: saveMa.pressed ? 0.96 : 1.0
                        Behavior on color { ColorAnimation { duration: 110 } }
                        Behavior on opacity { NumberAnimation { duration: 100 } }
                        Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

                        Row {
                            id: saveRow
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰆓"
                                color: Theme.textOnAccent
                                font.family: Theme.fontIcon
                                font.pixelSize: 11
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: win.exporting ? "Saving…" : "Save & Copy"
                                color: Theme.textOnAccent
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                        }
                        MouseArea { id: saveMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: win.exportAndFinish(false) }
                    }

                    Rectangle {
                        height: 26
                        width: askBtnRow.implicitWidth + 14
                        radius: Theme.radiusSm
                        color: askBtnMa.containsMouse ? Theme.islandPill : Theme.surfaceCard
                        scale: askBtnMa.pressed ? 0.96 : 1.0
                        Behavior on color { ColorAnimation { duration: 110 } }
                        Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

                        Row {
                            id: askBtnRow
                            anchors.centerIn: parent
                            spacing: 4
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰭹"
                                color: Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 11
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Ask"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Medium
                            }
                        }
                        MouseArea { id: askBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: win.exportAndFinish(true) }
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 24; height: 24; radius: Theme.radiusSm
                        color: xMa.containsMouse ? Theme.glassPillHover : "transparent"
                        Behavior on color { ColorAnimation { duration: 100 } }
                        Text { anchors.centerIn: parent; text: "×"; color: xMa.containsMouse ? Theme.textPrimary : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 14 }
                        MouseArea { id: xMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: CaptureService.closeAnnotator() }
                    }
                }
            }
        }

        // Subtle hover tooltip pill below toolbar
        Rectangle {
            z: 9
            anchors.top: toolbar.bottom
            anchors.topMargin: 8
            anchors.horizontalCenter: parent.horizontalCenter
            height: 22
            width: tipTxt.implicitWidth + 16
            radius: Theme.radiusPill
            color: Theme.alpha(Theme.glassPanel, 0.88)
            opacity: win.hoveredTip.length > 0 ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

            Text {
                id: tipTxt
                anchors.centerIn: parent
                text: win.hoveredTip
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.Medium
            }
        }

        // ---- Centered Screenshot Canvas Stage ----
        Item {
            id: captureStage
            width: win.stageW
            height: win.stageH
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 16
            opacity: 0.0
            scale: 0.975
            layer.enabled: stageEnterAnim.running

            Image {
                id: baseImg
                anchors.fill: parent
                source: CaptureService.annotatePath.length > 0 ? ("file://" + CaptureService.annotatePath) : ""
                fillMode: Image.Stretch
                cache: false
                asynchronous: true
                smooth: true
                onStatusChanged: {
                    if (status === Image.Ready && captureStage.opacity < 0.99 && !stageEnterAnim.running) {
                        stageEnterAnim.start();
                    }
                }
            }

            Canvas {
                id: drawCanvas
                anchors.fill: parent
                visible: win.shapes.length > 0 || win.draftShape !== null

                function drawSmoothStroke(ctx, pts, w, h) {
                    if (pts.length === 1) {
                        ctx.beginPath();
                        ctx.arc(pts[0].x * w, pts[0].y * h, ctx.lineWidth * 0.5, 0, Math.PI * 2);
                        ctx.fill();
                        return;
                    }
                    ctx.beginPath();
                    ctx.moveTo(pts[0].x * w, pts[0].y * h);
                    if (pts.length === 2) {
                        ctx.lineTo(pts[1].x * w, pts[1].y * h);
                    } else {
                        for (let i = 1; i < pts.length - 1; i++) {
                            const midX = ((pts[i].x + pts[i + 1].x) * 0.5) * w;
                            const midY = ((pts[i].y + pts[i + 1].y) * 0.5) * h;
                            ctx.quadraticCurveTo(pts[i].x * w, pts[i].y * h, midX, midY);
                        }
                        const last = pts[pts.length - 1];
                        ctx.lineTo(last.x * w, last.y * h);
                    }
                    ctx.stroke();
                }

                function drawShape(ctx, s, w, h, isDraft) {
                    if (!s) return;
                    ctx.save();
                    if (s.kind === "box") {
                        const x0 = Math.min(s.x0, s.x1) * w;
                        const y0 = Math.min(s.y0, s.y1) * h;
                        const rw = Math.abs(s.x1 - s.x0) * w;
                        const rh = Math.abs(s.y1 - s.y0) * h;
                        ctx.strokeStyle = s.color;
                        ctx.lineWidth = s.size;
                        ctx.lineJoin = "round";
                        ctx.strokeRect(x0, y0, rw, rh);
                    } else if (s.kind === "arrow") {
                        const ax = s.x0 * w;
                        const ay = s.y0 * h;
                        const bx = s.x1 * w;
                        const by = s.y1 * h;
                        const angle = Math.atan2(by - ay, bx - ax);
                        const head = Math.max(11, s.size * 3.6);
                        const spread = Math.PI / 6.5;
                        ctx.strokeStyle = s.color;
                        ctx.fillStyle = s.color;
                        ctx.lineWidth = s.size;
                        ctx.lineCap = "round";
                        ctx.beginPath();
                        ctx.moveTo(ax, ay);
                        ctx.lineTo(bx - Math.cos(angle) * head * 0.65, by - Math.sin(angle) * head * 0.65);
                        ctx.stroke();

                        ctx.beginPath();
                        ctx.moveTo(bx, by);
                        ctx.lineTo(bx - head * Math.cos(angle - spread), by - head * Math.sin(angle - spread));
                        ctx.lineTo(bx - head * Math.cos(angle + spread), by - head * Math.sin(angle + spread));
                        ctx.closePath();
                        ctx.fill();
                    } else if (s.kind === "pen" && Array.isArray(s.points) && s.points.length > 0) {
                        ctx.strokeStyle = s.color;
                        ctx.fillStyle = s.color;
                        ctx.lineWidth = s.size;
                        ctx.lineCap = "round";
                        ctx.lineJoin = "round";
                        drawSmoothStroke(ctx, s.points, w, h);
                    } else if (s.kind === "highlighter" && Array.isArray(s.points) && s.points.length > 0) {
                        ctx.globalAlpha = 0.36;
                        ctx.strokeStyle = s.color;
                        ctx.fillStyle = s.color;
                        ctx.lineWidth = s.size * 3.4;
                        ctx.lineCap = "round";
                        ctx.lineJoin = "round";
                        drawSmoothStroke(ctx, s.points, w, h);
                    } else if (s.kind === "blur") {
                        const nx0 = Math.min(s.x0, s.x1);
                        const ny0 = Math.min(s.y0, s.y1);
                        const nx1 = Math.max(s.x0, s.x1);
                        const ny1 = Math.max(s.y0, s.y1);
                        const rx = nx0 * w;
                        const ry = ny0 * h;
                        const rw = (nx1 - nx0) * w;
                        const rh = (ny1 - ny0) * h;
                        if (rw >= 2 && rh >= 2) {
                            const pxData = win.samplePixels;
                            const sw = win.sampleW;
                            const sh = win.sampleH;
                            if (pxData && sw > 0 && sh > 0) {
                                const block = Math.max(8, Math.round(s.size * 2.8));
                                for (let py = ry; py < ry + rh; py += block) {
                                    const bh = Math.min(block, ry + rh - py);
                                    for (let px = rx; px < rx + rw; px += block) {
                                        const bw = Math.min(block, rx + rw - px);
                                        const cx = Math.min(sw - 1, Math.max(0, Math.floor(((px + bw * 0.5) / w) * sw)));
                                        const cy = Math.min(sh - 1, Math.max(0, Math.floor(((py + bh * 0.5) / h) * sh)));
                                        const off = (cy * sw + cx) * 4;
                                        const r = pxData[off];
                                        const g = pxData[off + 1];
                                        const b = pxData[off + 2];
                                        ctx.fillStyle = "rgb(" + r + "," + g + "," + b + ")";
                                        ctx.fillRect(px, py, bw + 0.5, bh + 0.5);
                                    }
                                }
                            } else {
                                ctx.fillStyle = Theme.toCanvasRgba(Theme.glassPanel, 0.96);
                                ctx.fillRect(rx, ry, rw, rh);
                            }
                            if (isDraft) {
                                ctx.save();
                                ctx.setLineDash([4, 4]);
                                ctx.lineWidth = 1;
                                ctx.strokeStyle = Theme.toCanvasRgba(Theme.textPrimary, 0.65);
                                ctx.strokeRect(rx + 0.5, ry + 0.5, Math.max(0, rw - 1), Math.max(0, rh - 1));
                                ctx.restore();
                            }
                        }
                    } else if (s.kind === "text" && s.text) {
                        const fsize = Math.round(14 + s.size * 2.2);
                        ctx.font = "600 " + fsize + "px sans-serif";
                        ctx.textBaseline = "top";
                        ctx.lineWidth = 3.5;
                        ctx.strokeStyle = Theme.toCanvasRgba(Theme.glassPanel, 0.78);
                        ctx.strokeText(s.text, s.x * w, s.y * h);
                        ctx.fillStyle = s.color;
                        ctx.fillText(s.text, s.x * w, s.y * h);
                    }
                    ctx.restore();
                }

                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    for (let i = 0; i < win.shapes.length; i++) {
                        drawShape(ctx, win.shapes[i], width, height, false);
                    }
                    if (win.draftShape) {
                        drawShape(ctx, win.draftShape, width, height, true);
                    }
                }
            }

            // Inline Text Tool input (borderless tonal box with left accent bar)
            Rectangle {
                visible: win.typingText && !win.exporting
                x: Math.max(4, Math.min(captureStage.width - width - 4, win.textNormX * captureStage.width - 4))
                y: Math.max(4, Math.min(captureStage.height - height - 4, win.textNormY * captureStage.height - 4))
                width: Math.max(120, Math.min(captureStage.width - 16, textEditor.contentWidth + 28))
                height: 30
                radius: Theme.radiusSm
                color: Theme.alpha(Theme.glassPanel, 0.92)

                Rectangle {
                    anchors.left: parent.left
                    anchors.leftMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    width: 2
                    height: 18
                    radius: 1
                    color: win.activeColor
                }

                TextInput {
                    id: textEditor
                    anchors.fill: parent
                    anchors.leftMargin: 13
                    anchors.rightMargin: 8
                    verticalAlignment: TextInput.AlignVCenter
                    color: win.activeColor
                    font.family: Theme.fontUI
                    font.pixelSize: Math.round(14 + win.activeSize * 1.4)
                    font.weight: Font.DemiBold
                    selectionColor: Theme.selectionBg
                    Keys.onReturnPressed: win.commitPendingText()
                    Keys.onEnterPressed: win.commitPendingText()
                    Keys.onEscapePressed: {
                        win.typingText = false;
                        textEditor.text = "";
                    }
                }
            }

            // Pointer drawing interaction
            MouseArea {
                anchors.fill: parent
                enabled: !win.exporting
                cursorShape: win.tool === "text" ? Qt.IBeamCursor : Qt.CrossCursor

                onPressed: mouse => {
                    const nx = Math.max(0, Math.min(1, mouse.x / width));
                    const ny = Math.max(0, Math.min(1, mouse.y / height));
                    if (win.tool === "text") {
                        win.commitPendingText();
                        win.textNormX = nx;
                        win.textNormY = ny;
                        win.typingText = true;
                        Qt.callLater(() => textEditor.forceActiveFocus());
                        return;
                    }
                    win.commitPendingText();
                    win.drawing = true;
                    if (win.tool === "pen" || win.tool === "highlighter") {
                        win.draftShape = {
                            kind: win.tool,
                            points: [{ x: nx, y: ny }],
                            color: String(win.activeColor),
                            size: win.activeSize
                        };
                    } else {
                        win.draftShape = {
                            kind: win.tool,
                            x0: nx, y0: ny,
                            x1: nx, y1: ny,
                            color: String(win.activeColor),
                            size: win.activeSize
                        };
                    }
                    drawCanvas.requestPaint();
                }

                onPositionChanged: mouse => {
                    if (!win.drawing || !win.draftShape) return;
                    const nx = Math.max(0, Math.min(1, mouse.x / width));
                    const ny = Math.max(0, Math.min(1, mouse.y / height));
                    if (win.draftShape.kind === "pen" || win.draftShape.kind === "highlighter") {
                        const pts = win.draftShape.points;
                        if (pts.length > 0) {
                            const prev = pts[pts.length - 1];
                            const dx = (nx - prev.x) * width;
                            const dy = (ny - prev.y) * height;
                            if ((dx * dx + dy * dy) < 2.25) return; // Skip < 1.5px jitter for smooth 120Hz strokes
                        }
                        pts.push({ x: nx, y: ny });
                    } else {
                        win.draftShape.x1 = nx;
                        win.draftShape.y1 = ny;
                    }
                    drawCanvas.requestPaint();
                }

                onReleased: {
                    if (!win.drawing || !win.draftShape) return;
                    win.drawing = false;
                    const s = win.draftShape;
                    win.draftShape = null;
                    if (s.kind === "pen" || s.kind === "highlighter") {
                        if (s.points.length >= 2) {
                            win.pushShape(s);
                        } else {
                            drawCanvas.requestPaint();
                        }
                    } else if (Math.abs(s.x1 - s.x0) > 0.005 || Math.abs(s.y1 - s.y0) > 0.005) {
                        win.pushShape(s);
                    } else {
                        drawCanvas.requestPaint();
                    }
                }
            }
        }

        // Slim flat bottom tip pill (no nested keycap boxes)
        Rectangle {
            id: bottomDock
            opacity: 0.0
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 14
            height: 24
            width: annDockRow.implicitWidth + 20
            radius: Theme.radiusPill
            color: Theme.alpha(Theme.glassPanel, 0.88)

            Row {
                id: annDockRow
                anchors.centerIn: parent
                spacing: 8

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 5

                    Rectangle {
                        visible: win.tool !== "blur"
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6
                        height: 6
                        radius: 3
                        color: win.activeColor
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: win.toolLabel(win.tool)
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Math.round(win.srcW) + "×" + Math.round(win.srcH)
                        color: Theme.textSubtle
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 1
                    height: 10
                    color: Theme.alpha(Theme.textPrimary, 0.14)
                }

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7

                    Repeater {
                        model: [
                            { key: "1–6",    label: "Tools" },
                            { key: "[ ]",    label: "Size" },
                            { key: "Ctrl+Z", label: "Undo" },
                            { key: "Ctrl+S", label: "Save" },
                            { key: "Esc",    label: "Close" }
                        ]
                        delegate: Row {
                            id: annKeyEntry
                            required property int index
                            required property var modelData
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Text {
                                visible: annKeyEntry.index > 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: "·"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: annKeyEntry.modelData.key
                                color: Theme.textPrimary
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: annKeyEntry.modelData.label
                                color: Theme.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                        }
                    }
                }
            }
        }
    }
}
