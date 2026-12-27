import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import "../../../config"
import "../../../services"

// Non-focus-stealing live notification toast inside folded Island.
// Uses HoverHandler on the outer container so hovering the close button keeps toastHovered true.
Item {
    id: toast

    property bool shown: false
    property bool expanded: false
    property real animSlowMo: 1.0

    readonly property var toastNotif: NotifService.activeToast
    readonly property string toastIconSrc: (toastNotif && toastNotif.appIcon) ? Quickshell.iconPath(toastNotif.appIcon, true) : ""

    height: 58
    opacity: toast.shown ? 1.0 : 0.0
    visible: opacity > 0.01

    Behavior on opacity {
        NumberAnimation {
            duration: toast.expanded ? Math.round(45 * toast.animSlowMo) : 220
            easing.type: toast.expanded ? Easing.OutQuad : Easing.InOutSine
        }
    }

    HoverHandler {
        onHoveredChanged: {
            if (toast.shown) NotifService.toastHovered = hovered;
            else NotifService.toastHovered = false;
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: toast.shown
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            NotifService.dismissToast();
            if (mouse.button !== Qt.RightButton) {
                IslandState.openMode("notifs");
            }
        }
    }

    RowLayout {
        anchors.fill: parent
        spacing: Theme.spaceMd

        Rectangle {
            Layout.alignment: Qt.AlignVCenter
            width: 32
            height: 32
            radius: 9
            color: Theme.surfaceCard
            clip: true

            IconImage {
                anchors.centerIn: parent
                width: 20
                height: 20
                visible: toast.toastIconSrc.length > 0
                source: toast.toastIconSrc
            }

            Text {
                anchors.centerIn: parent
                visible: toast.toastIconSrc.length === 0
                text: "󰂚"
                color: Theme.accent
                font.family: Theme.fontIcon
                font.pixelSize: 15
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 1

            Text {
                Layout.fillWidth: true
                text: toast.toastNotif ? String(toast.toastNotif.summary || toast.toastNotif.appName || "Notification") : ""
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.DemiBold
                maximumLineCount: 1
                elide: Text.ElideRight
            }

            Text {
                Layout.fillWidth: true
                visible: !!(toast.toastNotif && toast.toastNotif.body && toast.toastNotif.body.length > 0)
                text: toast.toastNotif ? String(toast.toastNotif.body || "") : ""
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
                maximumLineCount: 1
                elide: Text.ElideRight
            }
        }

        Rectangle {
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: 22
            implicitHeight: 22
            radius: Theme.radiusSm
            color: toastCloseMouse.containsMouse ? Theme.alpha(Theme.red, 0.18) : "transparent"
            Behavior on color { ColorAnimation { duration: 110 } }

            Text {
                anchors.centerIn: parent
                text: "×"
                color: toastCloseMouse.containsMouse ? Theme.red : Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 14
            }

            MouseArea {
                id: toastCloseMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: NotifService.dismissToast()
            }
        }
    }
}
