import QtQuick
import "../config"

// Unified visibility-gated spectrum visualizer (replaces NotchBars + LiveVoiceBars).
Item {
    id: root

    property var bars: []
    property int barCount: 24
    property int barWidth: 2
    property int barSpacing: 1
    property int minBarH: 2
    property real meltScale: 1.0
    property color uniformColor: Theme.accent
    property var colorFn: null
    property int smoothMs: 0
    property int maxValue: 1000

    implicitWidth: root.barCount * root.barWidth + Math.max(0, root.barCount - 1) * root.barSpacing
    implicitHeight: 16
    clip: true

    Row {
        anchors.centerIn: parent
        spacing: root.barSpacing

        Repeater {
            model: root.barCount

            Rectangle {
                required property int index
                readonly property real rawVal: {
                    if (!root.visible || !root.bars || index >= root.bars.length) return 0.0;
                    const v = Number(root.bars[index] || 0);
                    return isNaN(v) ? 0.0 : Math.max(0.0, Math.min(1.0, v / Math.max(1, root.maxValue)));
                }
                readonly property real targetH: Math.max(
                    root.minBarH,
                    Math.min(
                        Math.max(root.minBarH, root.height - 3),
                        root.minBarH + rawVal * Math.max(0, root.height - 3 - root.minBarH) * Math.max(0.0, Math.min(1.0, root.meltScale))
                    )
                )

                anchors.verticalCenter: parent.verticalCenter
                width: root.barWidth
                height: targetH
                radius: Math.max(1, root.barWidth / 2)
                color: root.colorFn ? root.colorFn(index) : root.uniformColor

                Behavior on height {
                    enabled: root.visible && root.smoothMs > 0
                    NumberAnimation { duration: root.smoothMs; easing.type: Easing.OutCubic }
                }
            }
        }
    }
}
