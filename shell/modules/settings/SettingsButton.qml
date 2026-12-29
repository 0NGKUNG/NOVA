import QtQuick
import "../../config"

// Calm rounded action button with primary / subtle / ghost / danger variants.
Rectangle {
    id: btn

    property string text: ""
    property string icon: ""
    property string variant: "subtle" // "primary" | "subtle" | "ghost" | "danger"
    property bool compact: false
    property bool enabled: true

    signal clicked()

    readonly property bool isPrimary: btn.variant === "primary"
    readonly property bool isGhost: btn.variant === "ghost"
    readonly property bool isDanger: btn.variant === "danger"
    readonly property bool hasText: btn.text.length > 0
    readonly property bool hasIcon: btn.icon.length > 0

    implicitWidth: hasText
        ? (btnRow.implicitWidth + (compact ? 20 : 26))
        : (compact ? 28 : 34)
    implicitHeight: compact ? 28 : 34
    radius: 8
    opacity: btn.enabled ? 1.0 : 0.45

    color: {
        if (isPrimary) {
            return btnArea.pressed
                ? Theme.alpha(Theme.textPrimary, 0.76)
                : (btnArea.containsMouse ? Theme.alpha(Theme.textPrimary, 0.88) : Theme.textPrimary);
        }
        if (isDanger) {
            return btnArea.containsMouse
                ? Theme.alpha(Theme.red, 0.16)
                : "transparent";
        }
        if (isGhost) {
            return btnArea.containsMouse
                ? Theme.alpha(Theme.textPrimary, 0.08)
                : "transparent";
        }
        return btnArea.containsMouse
            ? Theme.alpha(Theme.textPrimary, 0.13)
            : Theme.alpha(Theme.textPrimary, 0.07);
    }

    border.width: (isPrimary || isGhost || isDanger) ? 0 : 1
    border.color: Theme.alpha(Theme.textPrimary, 0.10)

    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

    Row {
        id: btnRow
        anchors.centerIn: parent
        spacing: (btn.hasIcon && btn.hasText) ? 6 : 0

        Text {
            visible: btn.hasIcon
            anchors.verticalCenter: parent.verticalCenter
            text: btn.icon
            color: {
                if (btn.isPrimary) return Theme.textOnAccent;
                if (btn.isDanger) return btnArea.containsMouse ? Theme.red : Theme.textFeedMuted;
                if (btn.isGhost) return btnArea.containsMouse ? Theme.textPrimary : Theme.textSubtext0;
                return Theme.textPrimary;
            }
            font.family: Theme.fontIcon
            font.pixelSize: btn.compact ? 13 : 14
        }

        Text {
            visible: btn.hasText
            anchors.verticalCenter: parent.verticalCenter
            text: btn.text
            color: {
                if (btn.isPrimary) return Theme.textOnAccent;
                if (btn.isDanger) return btnArea.containsMouse ? Theme.red : Theme.textFeedMuted;
                if (btn.isGhost) return btnArea.containsMouse ? Theme.textPrimary : Theme.textSubtext0;
                return Theme.textPrimary;
            }
            font.family: Theme.fontUI
            font.pixelSize: btn.compact ? 11 : 12
            font.weight: btn.isPrimary ? Font.DemiBold : Font.Medium
        }
    }

    MouseArea {
        id: btnArea
        anchors.fill: parent
        hoverEnabled: true
        enabled: btn.enabled
        cursorShape: btn.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: btn.clicked()
    }
}
