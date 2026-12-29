import QtQuick
import QtQuick.Layouts
import "../../config"

// Shared full-width borderless page shell for all NOVA Settings pages.
// Provides uniform 32px/24px spacing, auto-clearing toast banner, smooth fade-in,
// QML-safe list helper, and viewport-pinned draggable scrollbar.
Flickable {
    id: shell

    contentWidth: width
    contentHeight: innerCol.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    property string toastText: ""
    property bool toastError: false
    default property alias content: innerCol.data

    function asList(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    function showToast(msg, isErr) {
        shell.toastText = String(msg || "");
        shell.toastError = !!isErr;
        if (shell.toastText.length > 0) toastTimer.restart();
    }

    function scrollToTopAndFade() {
        shell.contentY = 0;
        contentFade.restart();
    }

    Timer {
        id: toastTimer
        interval: 2800
        onTriggered: shell.toastText = ""
    }

    NumberAnimation {
        id: contentFade
        target: innerCol
        property: "opacity"
        from: 0.0
        to: 1.0
        duration: 130
        easing.type: Easing.OutCubic
    }

    ColumnLayout {
        id: innerCol
        width: Math.max(320, shell.width - 64)
        x: 32
        y: 24
        spacing: 24

        // Built-in borderless toast pill banner
        Rectangle {
            visible: shell.toastText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 38
            radius: 10
            color: shell.toastError ? Theme.surfaceErrorBg : Theme.alpha(Theme.textPrimary, 0.09)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 8

                Text {
                    text: shell.toastError ? "󰅙" : "󰄬"
                    color: shell.toastError ? Theme.red : Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 14
                }

                Text {
                    Layout.fillWidth: true
                    text: shell.toastText
                    color: shell.toastError ? Theme.red : Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
            }
        }
    }

    SettingsScrollBar { flickable: shell }
}
