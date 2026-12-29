import QtQuick
import QtQuick.Layouts
import "../../config"

// Horizontal split slider row aligned with SettingsRow controls (label left, 164px track + readout right).
Rectangle {
    id: slider

    property real value: 0
    property real from: 0
    property real to: 1
    property real stepSize: 0.01
    property color accentColor: Theme.textPrimary
    property string label: ""
    property string hint: ""
    property string valueText: ""
    property bool showDivider: true
    property bool enabled: true

    signal valueEdited(real nextValue)

    readonly property real normPos: {
        const span = slider.to - slider.from;
        if (span <= 0) return 0;
        return Math.max(0, Math.min(1, (slider.value - slider.from) / span));
    }

    function emitClamped(nextVal) {
        const step = slider.stepSize > 0 ? slider.stepSize : 0.01;
        const snapped = Math.round(nextVal / step) * step;
        const clamped = Math.max(slider.from, Math.min(slider.to, snapped));
        const fixed = Math.round(clamped * 10000) / 10000;
        slider.valueEdited(fixed);
    }

    function applyFromMouseX(mx, trackWidth) {
        if (trackWidth <= 0) return;
        const frac = Math.max(0, Math.min(1, mx / trackWidth));
        const raw = slider.from + frac * (slider.to - slider.from);
        slider.emitClamped(raw);
    }

    Layout.fillWidth: true
    implicitHeight: Math.max(60, sliderRow.implicitHeight + 24)
    color: "transparent"
    opacity: slider.enabled ? 1.0 : 0.45

    // Top inset hairline divider
    Rectangle {
        visible: slider.showDivider
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        height: 1
        color: Theme.hairline
    }

    RowLayout {
        id: sliderRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        spacing: 16

        // Left: Label & hint
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2

            Text {
                Layout.fillWidth: true
                text: slider.label
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 13
                font.weight: Font.Medium
            }

            Text {
                visible: slider.hint.length > 0
                Layout.fillWidth: true
                text: slider.hint
                color: Theme.textSubtle
                font.family: Theme.fontUI
                font.pixelSize: 12
                wrapMode: Text.Wrap
                lineHeight: 1.3
            }
        }

        // Right: Compact slider + tabular monospace readout pill
        RowLayout {
            Layout.alignment: Qt.AlignVCenter
            spacing: 12

            Item {
                id: trackHost
                Layout.preferredWidth: 164
                Layout.preferredHeight: 24

                Rectangle {
                    id: bgTrack
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    height: 5
                    radius: 2.5
                    color: Theme.alpha(Theme.textPrimary, 0.14)

                    Rectangle {
                        height: parent.height
                        radius: 2.5
                        width: Math.max(5, parent.width * slider.normPos)
                        color: Theme.alpha(slider.accentColor, 0.82)
                    }
                }

                // Soft hover / drag halo
                Rectangle {
                    width: 22
                    height: 22
                    radius: 11
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.max(-4, Math.min(bgTrack.width - 18, bgTrack.width * slider.normPos - 11))
                    color: Theme.alpha(slider.accentColor, (dragArea.containsMouse || dragArea.pressed) ? 0.20 : 0.0)
                    Behavior on color { ColorAnimation { duration: 120 } }
                }

                // Crisp circular white thumb
                Rectangle {
                    width: 14
                    height: 14
                    radius: 7
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.max(0, Math.min(bgTrack.width - width, bgTrack.width * slider.normPos - width / 2))
                    color: Theme.textPrimary
                    border.width: 1
                    border.color: Theme.alpha(Theme.textOnAccent, 0.25)
                }

                MouseArea {
                    id: dragArea
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: slider.enabled
                    cursorShape: slider.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onPressed: mouse => slider.applyFromMouseX(mouse.x, bgTrack.width)
                    onPositionChanged: mouse => {
                        if (pressed) slider.applyFromMouseX(mouse.x, bgTrack.width);
                    }
                    onWheel: wheel => {
                        const dir = wheel.angleDelta.y > 0 ? 1 : (wheel.angleDelta.y < 0 ? -1 : 0);
                        if (dir !== 0) {
                            const step = slider.stepSize > 0 ? slider.stepSize : 0.01;
                            slider.emitClamped(slider.value + dir * step);
                            wheel.accepted = true;
                        }
                    }
                }
            }

            // Tabular monospace readout pill
            Rectangle {
                Layout.preferredWidth: 74
                implicitHeight: 26
                radius: 6
                color: Theme.alpha(Theme.textPrimary, 0.06)
                border.width: 1
                border.color: Theme.alpha(Theme.textPrimary, 0.08)

                Text {
                    anchors.centerIn: parent
                    text: slider.valueText
                    color: Theme.textPrimary
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }
        }
    }
}
