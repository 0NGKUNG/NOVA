import QtQuick
import QtQuick.Shapes
import "../../../config"

// GPU-native concave bezel ear sprite for the expanded notch (draws on Frame 0 with zero Canvas delay).
Shape {
    id: ear

    property bool mirrored: false
    property color fillColor: Theme.glassPanel
    readonly property real k: (4 / 3) * Math.tan(Math.PI / 8)

    preferredRendererType: Shape.CurveRenderer
    antialiasing: true

    ShapePath {
        strokeWidth: -1
        strokeColor: "transparent"
        fillColor: ear.fillColor
        startX: ear.mirrored ? 0 : ear.width
        startY: 0

        PathLine {
            x: ear.mirrored ? ear.width : 0
            y: 0
        }
        PathCubic {
            control1X: ear.mirrored ? (ear.width - ear.k * ear.width * 1.02) : (ear.k * ear.width * 1.02)
            control1Y: 0
            control2X: ear.mirrored ? 0 : ear.width
            control2Y: ear.height - ear.k * ear.height
            x: ear.mirrored ? 0 : ear.width
            y: ear.height
        }
        PathLine {
            x: ear.mirrored ? 0 : ear.width
            y: 0
        }
    }
}
