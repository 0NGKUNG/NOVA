import QtQuick
import QtQuick.Layouts
import "../config"

// Unified transient Volume / Brightness OSD pill for the collapsed notch.
RowLayout {
    id: root

    property string icon: ""
    property int percent: 0
    property color accentColor: Theme.accent
    property bool muted: false

    readonly property real _frac: Math.max(0.0, Math.min(1.0, root.percent / 100.0))

    spacing: 8

    Text {
        text: root.icon
        color: root.muted ? Theme.textMuted : root.accentColor
        font.family: Theme.fontIcon
        font.pixelSize: 13
    }

    Rectangle {
        Layout.preferredWidth: 72
        height: 4
        radius: 2
        color: Theme.trackBg
        clip: true

        Rectangle {
            width: Math.round(parent.width * root._frac)
            height: parent.height
            radius: 2
            color: root.muted ? Theme.textMuted : root.accentColor
            Behavior on width { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
        }
    }

    Text {
        Layout.preferredWidth: 32
        horizontalAlignment: Text.AlignRight
        text: root.muted ? "Mute" : (Math.max(0, Math.min(100, root.percent)) + "%")
        color: root.muted ? Theme.textMuted : Theme.textPrimary
        font.family: Theme.fontMono
        font.pixelSize: 10
        font.weight: Font.Medium
    }
}
