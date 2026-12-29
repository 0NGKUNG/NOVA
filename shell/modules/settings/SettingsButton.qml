import QtQuick
import "../../config"

// Clean rounded action button with subtle / primary / danger variants.
Rectangle {
    id: btn

    property string text: ""
    property string icon: ""
    property string variant: "subtle" // "subtle" | "primary" | "danger"
    property bool compact: false
    property bool enabled: true

    signal clicked()

    readonly property bool isPrimary: btn.variant === "primary"
    readonly property bool isDanger: btn.variant === "danger"
    readonly property bool hasText: btn.text.length > 0
    readonly property bool hasIcon: btn.icon.length > 0

    implicitWidth: hasText
        ? (btnRow.implicitWidth + (compact ? 18 : 24))
        : (compact ? 26 : 32)
    implicitHeight: compact ? 26 : 32
    radius: 8
    opacity: btn.enabled ? 1.0 : 0.45

    color: {
        if (isPrimary) {
            return btnArea.pressed
                ? Theme.alpha(Theme.accent, 0.80)
                : (btnArea.containsMouse ? Theme.alpha(Theme.accent, 0.92) : Theme.accent);
        }
        if (isDanger) {
            return btnArea.containsMouse
                ? Theme.alpha(Theme.red, 0.26)
                : Theme.alpha(Theme.red, 0.14);
        }
        return btnArea.containsMouse ? Theme.islandPillHover : Theme.surfaceChip;
    }

    border.width: isPrimary ? 0 : 1
    border.color: isDanger
        ? Theme.alpha(Theme.red, 0.28)
        : Theme.alpha(Theme.textPrimary, 0.06)

    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

    Row {
        id: btnRow
        anchors.centerIn: parent
        spacing: (btn.hasIcon && btn.hasText) ? 6 : 0

        Text {
            visible: btn.hasIcon
            anchors.verticalCenter: parent.verticalCenter
            text: btn.icon
            color: btn.isPrimary
                ? Theme.textOnAccent
                : (btn.isDanger ? Theme.red : Theme.textSecondary)
            font.family: Theme.fontIcon
            font.pixelSize: btn.compact ? 12 : 13
        }

        Text {
            visible: btn.hasText
            anchors.verticalCenter: parent.verticalCenter
            text: btn.text
            color: btn.isPrimary
                ? Theme.textOnAccent
                : (btn.isDanger ? Theme.red : Theme.textPrimary)
            font.family: Theme.fontUI
            font.pixelSize: btn.compact ? 10 : 11
            font.weight: btn.isPrimary ? Font.Bold : Font.Medium
        }
    }

    MouseArea {
        id: btnArea
        anchors.fill: parent
        hoverEnabled: true
        enabled: btn.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: btn.clicked()
    }
}
