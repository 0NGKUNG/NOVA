import QtQuick
import "../../../config"

// Reusable GPU-cached concave bezel ear sprite for the expanded notch.
Canvas {
    id: ear

    property bool mirrored: false
    property color fillColor: Theme.glassPanel

    antialiasing: true

    onWidthChanged: if (visible) requestPaint()
    onHeightChanged: if (visible) requestPaint()
    onVisibleChanged: if (visible) requestPaint()
    onFillColorChanged: if (visible) requestPaint()
    Component.onCompleted: if (visible) requestPaint()

    onPaint: {
        const ctx = getContext("2d");
        ctx.clearRect(0, 0, width, height);
        const ew = width;
        const eh = height;
        const k = (4 / 3) * Math.tan(Math.PI / 8);

        ctx.beginPath();
        if (ear.mirrored) {
            ctx.moveTo(0, 0);
            ctx.lineTo(ew, 0);
            ctx.bezierCurveTo(ew - k * ew * 1.02, 0, 0, eh - k * eh, 0, eh);
        } else {
            ctx.moveTo(ew, 0);
            ctx.lineTo(0, 0);
            ctx.bezierCurveTo(k * ew * 1.02, 0, ew, eh - k * eh, ew, eh);
        }
        ctx.closePath();

        ctx.fillStyle = Theme.toCanvasRgba(ear.fillColor);
        ctx.fill();
    }
}
