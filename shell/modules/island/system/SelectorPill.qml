import QtQuick
import QtQuick.Layouts
import "../../../config"

// Reusable 56px rounded Bento selector pill (Wi-Fi / Bluetooth / Sound / Display).
Rectangle {
    id: pill

    property string icon: ""
    property string title: ""
    property string subtitle: ""
    property color accentColor: Theme.accent
    property bool active: false
    property bool connected: false
    property bool viewing: false
    property bool muted: false
    property bool acceptRightClick: false

    signal clicked()
    signal rightClicked()

    Layout.fillWidth: true
    Layout.preferredWidth: 1
    Layout.minimumHeight: 56
    Layout.preferredHeight: 56
    Layout.maximumHeight: 56
    radius: Theme.radiusXl
    color: pill.viewing
        ? Theme.alpha(pill.accentColor, 0.26)
        : (pill.connected
            ? Theme.alpha(pill.accentColor, 0.17)
            : (pill.active
                ? Theme.alpha(pill.accentColor, 0.11)
                : (pillMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)))
    border.width: 0
    scale: pillMouse.pressed ? 0.96 : 1.0

    Behavior on color { ColorAnimation { duration: 130 } }
    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 9
        anchors.rightMargin: 9
        spacing: 8

        Rectangle {
            Layout.minimumWidth: 34
            Layout.preferredWidth: 34
            Layout.maximumWidth: 34
            Layout.minimumHeight: 34
            Layout.preferredHeight: 34
            Layout.maximumHeight: 34
            radius: 17
            color: pill.connected
                ? Theme.alpha(pill.accentColor, 0.28)
                : (pill.active ? Theme.alpha(pill.accentColor, 0.18) : Theme.alpha(Theme.textPrimary, 0.09))

            Text {
                anchors.centerIn: parent
                text: pill.icon
                color: pill.connected
                    ? Theme.alpha(Theme.textPrimary, 0.92)
                    : (pill.active ? Theme.alpha(Theme.textPrimary, 0.80) : Theme.textMuted)
                font.family: Theme.fontIcon
                font.pixelSize: 15
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 0

            Text {
                Layout.fillWidth: true
                text: pill.title
                color: pill.active ? Theme.textPrimary : Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Bold
                elide: Text.ElideRight
            }

            Text {
                Layout.fillWidth: true
                text: pill.subtitle
                color: (pill.connected && !pill.muted) ? Theme.textSecondary : Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
                elide: Text.ElideRight
            }
        }

        Text {
            text: "›"
            color: pill.viewing ? pill.accentColor : Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 15
            font.weight: Font.Medium
        }
    }

    MouseArea {
        id: pillMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: pill.acceptRightClick ? (Qt.LeftButton | Qt.RightButton) : Qt.LeftButton
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton) pill.rightClicked();
            else pill.clicked();
        }
    }
}
