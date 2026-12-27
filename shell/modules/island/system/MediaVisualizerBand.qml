import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// 2-way mirrored live PipeWire spectrum visualizer band driven by MediaViz.
Item {
    id: vizBand

    RowLayout {
        anchors.fill: parent
        spacing: Theme.spaceXs

        Repeater {
            model: MediaViz.barCount

            delegate: Item {
                id: barSlot
                required property int index
                readonly property real norm: vizBand.visible ? Math.max(0.0, Math.min(1.0, (Number(MediaViz.bars[index] || 0) / 1000.0) * MediaViz.meltScale)) : 0.0
                readonly property color barCol: MediaViz.colorFor(index)
                readonly property real barH: Math.max(4, 4 + (height - 4) * barSlot.norm)

                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true

                // Soft behind-bar peak glow halo
                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width + 6
                    height: mainBar.height + 10
                    radius: Math.max(4, width * 0.5)
                    color: barSlot.barCol
                    opacity: Math.max(0.0, (barSlot.norm - 0.30) * 0.26)
                }

                // Main 2-way symmetric pill bar
                Rectangle {
                    id: mainBar
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    radius: Math.max(2, width * 0.5)
                    height: barSlot.barH
                    color: barSlot.barCol
                    opacity: 0.58 + 0.42 * barSlot.norm
                }
            }
        }
    }
}
