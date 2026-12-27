import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../utils/CalendarLogic.js" as CalLogic

// Custom Catppuccin-Mocha theme-matching vector icon for Calendar special dates.
// Renders a frosted birthday cake ("birthday") or a single glossy heart ("anniversary")
// tinted to tintColor via a lazy-loaded Canvas (zero FBO allocation for non-special cells).
Item {
    id: iconRoot

    property string emote: ""
    property color tintColor: Theme.mauve
    property int size: 14
    readonly property string iconKind: CalLogic.specialIconKind(iconRoot.emote)

    implicitWidth: size
    implicitHeight: size
    width: size
    height: size
    Layout.preferredWidth: size
    Layout.preferredHeight: size

    Loader {
        active: iconRoot.visible && iconRoot.iconKind.length > 0
        anchors.fill: parent
        sourceComponent: iconCanvasComp
    }

    Component {
        id: iconCanvasComp

        Canvas {
            id: c
            anchors.fill: parent

            onAvailableChanged: if (available) c.requestPaint()
            onWidthChanged: if (available) c.requestPaint()
            onHeightChanged: if (available) c.requestPaint()

            Connections {
                target: iconRoot
                function onIconKindChanged() { if (c.available) c.requestPaint(); }
                function onTintColorChanged() { if (c.available) c.requestPaint(); }
            }

            onPaint: {
                const ctx = getContext("2d");
                const w = width;
                const h = height;
                ctx.reset();
                if (w <= 0 || h <= 0) return;

                const s = Math.min(w, h) / 24;
                ctx.save();
                ctx.translate((w - 24 * s) / 2, (h - 24 * s) / 2);
                ctx.scale(s, s);

                const baseCol = iconRoot.tintColor;
                const kind = iconRoot.iconKind;

                if (kind === "anniversary") {
                    // Single balanced plump heart
                    ctx.beginPath();
                    ctx.moveTo(12, 21.0);
                    ctx.bezierCurveTo(10.6, 20.0, 2.2, 14.5, 2.2, 8.6);
                    ctx.bezierCurveTo(2.2, 5.1, 4.9, 2.8, 7.9, 2.8);
                    ctx.bezierCurveTo(9.8, 2.8, 11.2, 3.8, 12.0, 5.4);
                    ctx.bezierCurveTo(12.8, 3.8, 14.2, 2.8, 16.1, 2.8);
                    ctx.bezierCurveTo(19.1, 2.8, 21.8, 5.1, 21.8, 8.6);
                    ctx.bezierCurveTo(21.8, 14.5, 13.4, 20.0, 12, 21.0);
                    ctx.closePath();

                    const heartGrad = ctx.createLinearGradient(0, 2.8, 0, 21.0);
                    heartGrad.addColorStop(0, Theme.toCanvasRgba(baseCol, 1.0));
                    heartGrad.addColorStop(1, Theme.toCanvasRgba(Qt.darker(baseCol, 1.14), 0.96));
                    ctx.fillStyle = heartGrad;
                    ctx.fill();

                    // Delicate frosted-glass specular highlight on upper-left lobe
                    ctx.beginPath();
                    ctx.moveTo(5.6, 8.3);
                    ctx.quadraticCurveTo(5.9, 5.6, 8.3, 5.4);
                    ctx.strokeStyle = Theme.toCanvasRgba(Theme.textWhite, 0.36);
                    ctx.lineWidth = 1.7;
                    ctx.lineCap = "round";
                    ctx.stroke();
                } else if (kind === "birthday") {
                    // Rounded cake base (x: 3.0..21.0, y: 11.2..21.6)
                    ctx.beginPath();
                    ctx.moveTo(5.0, 11.2);
                    ctx.lineTo(19.0, 11.2);
                    ctx.quadraticCurveTo(21.0, 11.2, 21.0, 13.2);
                    ctx.lineTo(21.0, 18.6);
                    ctx.quadraticCurveTo(21.0, 21.6, 18.0, 21.6);
                    ctx.lineTo(6.0, 21.6);
                    ctx.quadraticCurveTo(3.0, 21.6, 3.0, 18.6);
                    ctx.lineTo(3.0, 13.2);
                    ctx.quadraticCurveTo(3.0, 11.2, 5.0, 11.2);
                    ctx.closePath();

                    const cakeGrad = ctx.createLinearGradient(0, 11.2, 0, 21.6);
                    cakeGrad.addColorStop(0, Theme.toCanvasRgba(baseCol, 0.98));
                    cakeGrad.addColorStop(1, Theme.toCanvasRgba(Qt.darker(baseCol, 1.12), 0.96));
                    ctx.fillStyle = cakeGrad;
                    ctx.fill();

                    // Subtle horizontal cream layer stripe
                    ctx.fillStyle = Theme.toCanvasRgba(Theme.textWhite, 0.22);
                    ctx.fillRect(3.0, 16.8, 18.0, 1.4);

                    // Scalloped snowy icing drip across the top
                    ctx.beginPath();
                    ctx.moveTo(3.0, 12.6);
                    ctx.quadraticCurveTo(3.0, 10.8, 5.0, 10.8);
                    ctx.lineTo(19.0, 10.8);
                    ctx.quadraticCurveTo(21.0, 10.8, 21.0, 12.6);
                    ctx.lineTo(21.0, 13.6);
                    ctx.quadraticCurveTo(19.2, 15.2, 17.5, 13.3);
                    ctx.quadraticCurveTo(16.5, 12.3, 15.5, 13.5);
                    ctx.quadraticCurveTo(13.8, 15.2, 12.0, 13.3);
                    ctx.quadraticCurveTo(10.2, 15.2, 8.5, 13.5);
                    ctx.quadraticCurveTo(7.5, 12.3, 6.5, 13.3);
                    ctx.quadraticCurveTo(4.8, 15.2, 3.0, 13.6);
                    ctx.closePath();
                    ctx.fillStyle = Theme.toCanvasRgba(Theme.textPrimary, 0.94);
                    ctx.fill();

                    // Slim centered candle (x: 10.7..13.3, y: 6.2..11.2)
                    ctx.beginPath();
                    ctx.moveTo(10.7, 11.2);
                    ctx.lineTo(10.7, 7.1);
                    ctx.quadraticCurveTo(10.7, 6.2, 11.6, 6.2);
                    ctx.lineTo(12.4, 6.2);
                    ctx.quadraticCurveTo(13.3, 6.2, 13.3, 7.1);
                    ctx.lineTo(13.3, 11.2);
                    ctx.closePath();
                    ctx.fillStyle = Theme.toCanvasRgba(Theme.textPrimary, 0.95);
                    ctx.fill();

                    // Tiny horizontal tint stripe on candle
                    ctx.fillStyle = Theme.toCanvasRgba(baseCol, 0.55);
                    ctx.fillRect(10.7, 8.3, 2.6, 1.0);

                    // Glowing teardrop flame outer (peach)
                    ctx.beginPath();
                    ctx.moveTo(12.0, 1.0);
                    ctx.bezierCurveTo(13.8, 2.6, 14.3, 4.3, 13.2, 5.4);
                    ctx.quadraticCurveTo(12.0, 6.2, 10.8, 5.4);
                    ctx.bezierCurveTo(9.7, 4.3, 10.2, 2.6, 12.0, 1.0);
                    ctx.closePath();
                    ctx.fillStyle = Theme.toCanvasRgba(Theme.peach, 0.98);
                    ctx.fill();

                    // Glowing teardrop flame inner core (yellow)
                    ctx.beginPath();
                    ctx.moveTo(12.0, 2.6);
                    ctx.bezierCurveTo(12.9, 3.5, 13.2, 4.5, 12.6, 5.1);
                    ctx.quadraticCurveTo(12.0, 5.5, 11.4, 5.1);
                    ctx.bezierCurveTo(10.8, 4.5, 11.1, 3.5, 12.0, 2.6);
                    ctx.closePath();
                    ctx.fillStyle = Theme.toCanvasRgba(Theme.yellow, 1.0);
                    ctx.fill();
                }

                ctx.restore();
            }
        }
    }

    Text {
        visible: iconRoot.iconKind.length === 0 && iconRoot.emote.length > 0
        anchors.centerIn: parent
        text: iconRoot.emote
        font.pixelSize: Math.max(9, iconRoot.size - 2)
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
}
