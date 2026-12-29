import QtQuick
import "../../config"
import "../../services"
import "AnnotateDraw.js" as AnnotateDraw

// Screenshot canvas stage for CaptureAnnotateWindow: base image, Canvas overlay, inline text editor, pointer drawing.
Item {
    id: stage

    required property var shapes
    property var draftShape: null
    property string tool: "arrow"
    property color activeColor: Theme.red
    property real activeSize: 4.5
    property bool exporting: false
    property bool typingText: false
    property real textNormX: 0
    property real textNormY: 0
    property var samplePixels: null
    property int sampleW: 0
    property int sampleH: 0

    readonly property real imageSourceWidth: baseImg.sourceSize.width
    readonly property real imageSourceHeight: baseImg.sourceSize.height
    readonly property bool imageReady: baseImg.status === Image.Ready

    property bool _drawing: false

    signal imageBecameReady()
    signal shapeCommitted(var shape)
    signal draftChanged(var shape)
    signal textPlacementRequested(real nx, real ny)
    signal textCommitted(string text)
    signal textCancelled()

    function requestPaint() {
        drawCanvas.requestPaint();
    }

    function focusTextEditor() {
        Qt.callLater(() => textEditor.forceActiveFocus());
    }

    function commitPendingText() {
        if (!stage.typingText) return;
        const txt = String(textEditor.text || "").trim();
        textEditor.text = "";
        stage.textCommitted(txt);
    }

    Image {
        id: baseImg
        anchors.fill: parent
        source: CaptureService.annotatePath.length > 0 ? ("file://" + CaptureService.annotatePath) : ""
        fillMode: Image.Stretch
        cache: false
        asynchronous: true
        smooth: true
        onStatusChanged: {
            if (status === Image.Ready) stage.imageBecameReady();
        }
    }

    Canvas {
        id: drawCanvas
        anchors.fill: parent
        visible: stage.shapes.length > 0 || stage.draftShape !== null

        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            const colors = {
                blurFallback: Theme.toCanvasRgba(Theme.glassPanel, 0.96),
                draftStroke: Theme.toCanvasRgba(Theme.textPrimary, 0.65),
                textStroke: Theme.toCanvasRgba(Theme.glassPanel, 0.78)
            };
            for (let i = 0; i < stage.shapes.length; i++) {
                AnnotateDraw.drawShape(
                    ctx, stage.shapes[i], width, height, false,
                    stage.samplePixels, stage.sampleW, stage.sampleH, colors
                );
            }
            if (stage.draftShape) {
                AnnotateDraw.drawShape(
                    ctx, stage.draftShape, width, height, true,
                    stage.samplePixels, stage.sampleW, stage.sampleH, colors
                );
            }
        }
    }

    // Inline Text Tool input (borderless tonal box with left accent bar)
    Rectangle {
        visible: stage.typingText && !stage.exporting
        x: Math.max(4, Math.min(stage.width - width - 4, stage.textNormX * stage.width - 4))
        y: Math.max(4, Math.min(stage.height - height - 4, stage.textNormY * stage.height - 4))
        width: Math.max(120, Math.min(stage.width - 16, textEditor.contentWidth + 28))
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
            color: stage.activeColor
        }

        TextInput {
            id: textEditor
            anchors.fill: parent
            anchors.leftMargin: 13
            anchors.rightMargin: 8
            verticalAlignment: TextInput.AlignVCenter
            color: stage.activeColor
            font.family: Theme.fontUI
            font.pixelSize: Math.round(14 + stage.activeSize * 1.4)
            font.weight: Font.DemiBold
            selectionColor: Theme.selectionBg
            Keys.onReturnPressed: stage.commitPendingText()
            Keys.onEnterPressed: stage.commitPendingText()
            Keys.onEscapePressed: {
                textEditor.text = "";
                stage.textCancelled();
            }
        }
    }

    // Pointer drawing interaction
    MouseArea {
        anchors.fill: parent
        enabled: !stage.exporting
        cursorShape: stage.tool === "text" ? Qt.IBeamCursor : Qt.CrossCursor

        onPressed: mouse => {
            const nx = Math.max(0, Math.min(1, mouse.x / width));
            const ny = Math.max(0, Math.min(1, mouse.y / height));
            if (stage.tool === "text") {
                stage.commitPendingText();
                stage.textPlacementRequested(nx, ny);
                stage.focusTextEditor();
                return;
            }
            stage.commitPendingText();
            stage._drawing = true;
            if (stage.tool === "pen" || stage.tool === "highlighter") {
                stage.draftChanged({
                    kind: stage.tool,
                    points: [{ x: nx, y: ny }],
                    color: String(stage.activeColor),
                    size: stage.activeSize
                });
            } else {
                stage.draftChanged({
                    kind: stage.tool,
                    x0: nx, y0: ny,
                    x1: nx, y1: ny,
                    color: String(stage.activeColor),
                    size: stage.activeSize
                });
            }
            drawCanvas.requestPaint();
        }

        onPositionChanged: mouse => {
            if (!stage._drawing || !stage.draftShape) return;
            const nx = Math.max(0, Math.min(1, mouse.x / width));
            const ny = Math.max(0, Math.min(1, mouse.y / height));
            if (stage.draftShape.kind === "pen" || stage.draftShape.kind === "highlighter") {
                const pts = stage.draftShape.points;
                if (pts.length > 0) {
                    const prev = pts[pts.length - 1];
                    const dx = (nx - prev.x) * width;
                    const dy = (ny - prev.y) * height;
                    if ((dx * dx + dy * dy) < 2.25) return; // Skip < 1.5px jitter for smooth 120Hz strokes
                }
                pts.push({ x: nx, y: ny });
            } else {
                stage.draftShape.x1 = nx;
                stage.draftShape.y1 = ny;
            }
            drawCanvas.requestPaint();
        }

        onReleased: {
            if (!stage._drawing || !stage.draftShape) return;
            stage._drawing = false;
            const s = stage.draftShape;
            stage.draftChanged(null);
            if (s.kind === "pen" || s.kind === "highlighter") {
                if (s.points.length >= 2) {
                    stage.shapeCommitted(s);
                } else {
                    drawCanvas.requestPaint();
                }
            } else if (Math.abs(s.x1 - s.x0) > 0.005 || Math.abs(s.y1 - s.y0) > 0.005) {
                stage.shapeCommitted(s);
            } else {
                drawCanvas.requestPaint();
            }
        }
    }
}
