import QtQuick
import "../../config"
import "../../services"

// Collapsed-notch low-latency 18-band speech spectrum visualizer.
// Speaker-reactive palette (NOVA blue gradient / User white gradient), zero fake idle animation,
// zero per-frame JS array allocations: each bar interpolates directly toward its target band.
Item {
    id: lv

    property int barCount: 18
    property color barColor: Theme.textWhite
    property bool useSpeakerPalette: true

    readonly property bool isNovaSpeaking: VoiceService.voiceLiveSpeaker === "nova"

    property color col1: lv.isNovaSpeaking ? Theme.cyan : Theme.textSubtext0
    property color col2: lv.isNovaSpeaking ? Theme.blue : Theme.textWhite
    property color col3: lv.isNovaSpeaking ? Theme.lavender : Theme.textSubtext0

    Behavior on col1 { ColorAnimation { duration: 220; easing.type: Easing.OutCubic } }
    Behavior on col2 { ColorAnimation { duration: 220; easing.type: Easing.OutCubic } }
    Behavior on col3 { ColorAnimation { duration: 220; easing.type: Easing.OutCubic } }

    function colorFor(idx) {
        if (!lv.useSpeakerPalette) return lv.barColor;
        const t = Math.max(0, Math.min(1, idx / Math.max(1, lv.barCount - 1)));
        const a = t <= 0.5 ? lv.col1 : lv.col2;
        const b = t <= 0.5 ? lv.col2 : lv.col3;
        const u = t <= 0.5 ? t * 2.0 : (t - 0.5) * 2.0;
        return Qt.rgba(a.r + (b.r - a.r) * u, a.g + (b.g - a.g) * u, a.b + (b.b - a.b) * u, 1.0);
    }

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
                    if (!lv.visible) return 0.0;
                    const arr = VoiceService.voiceLiveBands;
                    if (!arr || arr.length === 0) return 0.0;
                    const srcIdx = (lv.barCount === arr.length)
                        ? index
                        : Math.min(arr.length - 1, Math.round(index * (arr.length - 1) / Math.max(1, lv.barCount - 1)));
                    const raw = Math.max(0.0, Math.min(1.0, Number(arr[srcIdx] || 0) / 1000.0));
                    // Continuous soft-knee lift for mic input so user bars taper organically without clipping
                    return lv.isNovaSpeaking
                        ? raw
                        : ((raw * 1.55) / (1.0 + raw * 0.55));
                }

                readonly property color barCol: lv.colorFor(index)
                readonly property real barH: Math.max(3, 3 + (height - 2) * slot.norm)

                width: lv.barWidth
                height: lv.height

                // Soft behind-bar peak glow halo
                Rectangle {
                    anchors.centerIn: parent
                    width: lv.barWidth + 3
                    height: mainBar.height + 5
                    radius: Math.max(3, width * 0.5)
                    color: slot.barCol
                    opacity: Math.max(0.0, (slot.norm - 0.18) * 0.28)
                }

                // Symmetric rounded pill bar interpolated smoothly at 120Hz
                Rectangle {
                    id: mainBar
                    anchors.centerIn: parent
                    width: lv.barWidth
                    height: slot.barH
                    radius: width * 0.5
                    color: slot.barCol
                    opacity: 0.42 + 0.58 * slot.norm

                    Behavior on height { NumberAnimation { duration: 65; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 80; easing.type: Easing.OutCubic } }
                }
            }
        }
    }
}
