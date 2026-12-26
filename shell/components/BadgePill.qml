import QtQuick
import "../config"

// Compact semantic pill badge for counts, statuses, shortcuts & tags.
Rectangle {
    id: pill

    property string text: ""
    property string tone: "neutral" // "neutral" | "accent" | "success" | "warn" | "danger" | "mauve"
    property bool mono: false
    property int pixelSize: 9

    readonly property color _bg: {
        if (tone === "accent") return Theme.accentTint;
        if (tone === "success") return Theme.successTint;
        if (tone === "warn") return Theme.warnTint;
        if (tone === "danger") return Theme.dangerTint;
        if (tone === "mauve") return Theme.mauveTint;
        return Theme.surfaceChip;
    }

    readonly property color _fg: {
        if (tone === "accent") return Theme.accent;
        if (tone === "success") return Theme.green;
        if (tone === "warn") return Theme.yellow;
        if (tone === "danger") return Theme.red;
        if (tone === "mauve") return Theme.mauve;
        return Theme.textSubtext0;
    }

    implicitWidth: label.implicitWidth + 10
    implicitHeight: 17
    radius: Theme.radiusXs
    color: _bg

    Text {
        id: label
        anchors.centerIn: parent
        text: pill.text
        color: pill._fg
        font.family: pill.mono ? Theme.fontMono : Theme.fontUI
        font.pixelSize: pill.pixelSize
        font.weight: Font.Medium
    }
}
