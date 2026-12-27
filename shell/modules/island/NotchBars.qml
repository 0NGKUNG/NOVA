import QtQuick
import "../../services"

// Unified 24-bar center-out visualizer for the collapsed notch,
// matching SystemTab's rounded pill + behind-bar peak glow halo style
// with integer pixel widths so every bar is identical.
Item {
    id: nb

    implicitWidth: 112
    implicitHeight: 20
    clip: false

    // Keep every bar an identical integer width while distributing spacing to span exact idle content width
    readonly property int barWidth: Math.max(2, Math.floor((nb.width - (MediaViz.barCount - 1)) / MediaViz.barCount))
    readonly property real barSpacing: MediaViz.barCount > 1
        ? Math.max(1.0, (nb.width - MediaViz.barCount * barWidth) / (MediaViz.barCount - 1))
        : 0

    Row {
        anchors.centerIn: parent
        height: nb.height
        spacing: nb.barSpacing

        Repeater {
            model: MediaViz.barCount

            delegate: Item {
                id: barSlot
                required property int index
                readonly property real norm: nb.visible ? Math.max(0.0, Math.min(1.0, (Number(MediaViz.bars[index] || 0) / 1000.0) * MediaViz.meltScale)) : 0.0
                readonly property color barCol: MediaViz.colorFor(index)
                readonly property real barH: Math.max(3, 3 + (height - 3) * barSlot.norm)

                width: nb.barWidth
                height: nb.height

                // Soft behind-bar peak glow halo (matches SystemTab)
                Rectangle {
                    anchors.centerIn: parent
                    width: nb.barWidth + 3
                    height: mainBar.height + 5
                    radius: Math.max(3, width * 0.5)
                    color: barSlot.barCol
                    opacity: Math.max(0.0, (barSlot.norm - 0.30) * 0.28)
                }

                // Main symmetric pill bar (matches SystemTab)
                Rectangle {
                    id: mainBar
                    anchors.centerIn: parent
                    width: nb.barWidth
                    height: barSlot.barH
                    radius: width * 0.5
                    color: barSlot.barCol
                    opacity: 0.58 + 0.42 * barSlot.norm
                }
            }
        }
    }
}
