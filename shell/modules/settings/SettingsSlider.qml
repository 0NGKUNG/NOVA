import QtQuick
import QtQuick.Layouts
import "../../config"

// Smooth interactive click-and-drag slider with pill value readout.
ColumnLayout {
    id: slider

    property real value: 0
    property real from: 0
    property real to: 1
    property real stepSize: 0.01
    property color accentColor: Theme.accent
    property string label: ""
    property string hint: ""
    property string valueText: ""

    signal valueEdited(real nextValue)

    readonly property real normPos: {
        const span = slider.to - slider.from;
        if (span <= 0) return 0;
        return Math.max(0, Math.min(1, (slider.value - slider.from) / span));
    }

    function applyFromMouseX(mx, trackWidth) {
        if (trackWidth <= 0) return;
        const frac = Math.max(0, Math.min(1, mx / trackWidth));
        const raw = slider.from + frac * (slider.to - slider.from);
        const step = slider.stepSize > 0 ? slider.stepSize : 0.01;
        const snapped = Math.round(raw / step) * step;
        const clamped = Math.max(slider.from, Math.min(slider.to, snapped));
        const fixed = Math.round(clamped * 10000) / 10000;
        slider.valueEdited(fixed);
    }

    Layout.fillWidth: true
    spacing: 6

    RowLayout {
        Layout.fillWidth: true
        spacing: 10

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 1

            Text {
                Layout.fillWidth: true
                text: slider.label
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.Medium
            }

            Text {
                visible: slider.hint.length > 0
                Layout.fillWidth: true
                text: slider.hint
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
                wrapMode: Text.Wrap
            }
        }

        Rectangle {
            implicitWidth: Math.max(54, readoutTxt.implicitWidth + 14)
            implicitHeight: 22
            radius: 6
            color: Theme.surfaceInset
            border.width: 1
            border.color: Theme.alpha(Theme.textPrimary, 0.06)

            Text {
                id: readoutTxt
                anchors.centerIn: parent
                text: slider.valueText
                color: Theme.textPrimary
                font.family: Theme.fontMono
                font.pixelSize: 10
                font.weight: Font.DemiBold
            }
        }
    }

    Item {
        id: trackHost
        Layout.fillWidth: true
        Layout.preferredHeight: 22

        Rectangle {
            id: bgTrack
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: 6
            radius: 3
            color: Theme.trackBg

            Rectangle {
                height: parent.height
                radius: 3
                width: Math.max(6, parent.width * slider.normPos)
                color: slider.accentColor
            }
        }

        // Soft hover/drag halo ring
        Rectangle {
            id: halo
            width: 24
            height: 24
            radius: 12
            anchors.verticalCenter: parent.verticalCenter
            x: Math.max(-5, Math.min(bgTrack.width - 19, bgTrack.width * slider.normPos - 12))
            color: Theme.alpha(slider.accentColor, (dragArea.containsMouse || dragArea.pressed) ? 0.24 : 0.0)
            Behavior on color { ColorAnimation { duration: 120 } }
        }

        // Circular knob
        Rectangle {
            id: knob
            width: (dragArea.containsMouse || dragArea.pressed) ? 16 : 14
            height: width
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            x: Math.max(0, Math.min(bgTrack.width - width, bgTrack.width * slider.normPos - width / 2))
            color: Theme.textPrimary
            border.width: 2
            border.color: slider.accentColor
            Behavior on width { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
        }

        MouseArea {
            id: dragArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPressed: mouse => slider.applyFromMouseX(mouse.x, bgTrack.width)
            onPositionChanged: mouse => {
                if (pressed) slider.applyFromMouseX(mouse.x, bgTrack.width);
            }
        }
    }
}
