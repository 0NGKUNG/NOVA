import QtQuick
import "../../config"
import "../../services"

// Collapsed-notch low-latency 18-band speech spectrum visualizer.
// Single unified color, zero fake idle animation, zero per-frame JS array allocations:
// each bar interpolates directly toward its target band with smooth GPU-driven damping.
Item {
    id: lv

    property int barCount: 18
    property color barColor: Theme.accent

    implicitWidth: 112
    implicitHeight: 20
    clip: false

    readonly property int barWidth: Math.max(2, Math.floor((lv.width - (lv.barCount - 1)) / lv.barCount))
    readonly property real barSpacing: lv.barCount > 1
        ? Math.max(1.0, (lv.width - lv.barCount * barWidth) / (lv.barCount - 1))
        : 0

    Row {
        anchors.centerIn: parent
        height: lv.height
        spacing: lv.barSpacing

        Repeater {
            model: lv.barCount

            delegate: Item {
                id: slot
                required property int index
                readonly property real norm: {
                    const arr = VoiceService.voiceLiveBands;
                    if (!arr || arr.length === 0) return 0.0;
                    const srcIdx = (lv.barCount === arr.length)
                        ? index
                        : Math.min(arr.length - 1, Math.round(index * (arr.length - 1) / Math.max(1, lv.barCount - 1)));
                    const v = Math.max(0.0, Math.min(1.0, Number(arr[srcIdx] || 0) / 1000.0));
                    return v;
                }

                property real barH: Math.max(3, 3 + (height - 2) * slot.norm)

                // Fast GPU-composited smoothing per bar (zero array cloning, zero binding loops).
                Behavior on barH {
                    NumberAnimation {
                        duration: 48
                        easing.type: Easing.OutQuad
                    }
                }

                width: lv.barWidth
                height: lv.height

                // Soft behind-bar peak glow halo
                Rectangle {
                    anchors.centerIn: parent
                    width: lv.barWidth + 3
                    height: mainBar.height + 5
                    radius: Math.max(3, width * 0.5)
                    color: lv.barColor
                    opacity: Math.max(0.0, (slot.norm - 0.16) * 0.38)
                }

                // Symmetric rounded pill bar driven by real speech frequency band
                Rectangle {
                    id: mainBar
                    anchors.centerIn: parent
                    width: lv.barWidth
                    height: slot.barH
                    radius: width * 0.5
                    color: lv.barColor
                    opacity: 0.45 + 0.55 * slot.norm
                }
            }
        }
    }
}
