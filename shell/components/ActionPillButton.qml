import QtQuick
import QtQuick.Layouts
import "../config"

// Borderless frosted pill button shared across tabs, overlays & approval cards.
Rectangle {
    id: btn

    property string text: ""
    property string icon: ""
    property string variant: "default" // "default" | "accent" | "success" | "danger" | "ghost"
    property bool compact: false
    property bool enabled: true
    property alias hovered: hit.containsMouse

    signal clicked()

    readonly property color _bgNormal: {
        if (variant === "accent") return Theme.accentTint;
        if (variant === "success") return Theme.successTint;
        if (variant === "danger") return Theme.dangerTint;
        if (variant === "ghost") return "transparent";
        return Theme.surfaceCard;
    }

    readonly property color _bgHover: {
        if (variant === "accent") return Theme.accentTintHover;
        if (variant === "success") return Theme.successTintHover;
        if (variant === "danger") return Theme.dangerTintHover;
        if (variant === "ghost") return Theme.glassPillHover;
        return Theme.islandPillHover;
    }

    readonly property color _fg: {
        if (!btn.enabled) return Theme.textDim;
        if (variant === "accent") return Theme.accent;
        if (variant === "success") return Theme.green;
        if (variant === "danger") return Theme.red;
        if (variant === "ghost") return hit.containsMouse ? Theme.textPrimary : Theme.textSubtext0;
        return Theme.textPrimary;
    }

    implicitWidth: row.implicitWidth + (compact ? 14 : 20)
    implicitHeight: compact ? 24 : 28
    radius: compact ? Theme.radiusSm : Theme.radiusMd
    color: (btn.enabled && hit.containsMouse) ? _bgHover : _bgNormal
    opacity: btn.enabled ? 1.0 : 0.55

    Behavior on color { ColorAnimation { duration: Theme.animFast } }

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 5

        Text {
            visible: btn.icon.length > 0
            text: btn.icon
            color: btn._fg
            font.family: Theme.fontIcon
            font.pixelSize: btn.compact ? 11 : 12
        }

        Text {
            visible: btn.text.length > 0
            text: btn.text
            color: btn._fg
            font.family: Theme.fontUI
            font.pixelSize: btn.compact ? 10 : 11
            font.weight: (btn.variant === "success" || btn.variant === "danger") ? Font.DemiBold : Font.Medium
        }
    }

    MouseArea {
        id: hit
        anchors.fill: parent
        enabled: btn.enabled
        hoverEnabled: true
        cursorShape: btn.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: btn.clicked()
    }
}
