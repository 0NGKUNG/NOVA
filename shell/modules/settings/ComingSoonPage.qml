import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Placeholder card for Phase B & C Settings pages with quick jump back to Notch tabs.
Item {
    id: root

    property string pageId: ""
    property string pageLabel: ""
    property string pageSubtitle: ""
    property string pagePhase: "B"

    signal closeWindowRequested()

    readonly property string notchTargetTab: {
        if (root.pageId === "system") return "system";
        if (root.pageId === "agents") return "agents";
        if (root.pageId === "memory") return "chat";
        if (root.pageId === "diagnostics") return "apps";
        return "";
    }

    Rectangle {
        anchors.centerIn: parent
        width: 440
        implicitHeight: boxCol.implicitHeight + 48
        radius: Theme.radiusMd
        color: Theme.surfaceCard
        border.width: 1
        border.color: Theme.surfaceBorderSubtle

        ColumnLayout {
            id: boxCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 24
            spacing: 12

            Rectangle {
                implicitWidth: phLbl.implicitWidth + 16
                implicitHeight: 22
                radius: 11
                color: Theme.alpha(Theme.accent, 0.18)

                Text {
                    id: phLbl
                    anchors.centerIn: parent
                    text: "Coming in Phase " + root.pagePhase
                    color: Theme.accent
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Bold
                }
            }

            Text {
                text: root.pageLabel
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 16
                font.weight: Font.Bold
            }

            Text {
                Layout.fillWidth: true
                text: root.pageSubtitle + ". This page is scheduled next in NOVA Settings Phase " + root.pagePhase + "."
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
                wrapMode: Text.Wrap
            }

            Rectangle {
                visible: root.notchTargetTab.length > 0
                Layout.topMargin: 6
                implicitWidth: jmpTxt.implicitWidth + 24
                height: 32
                radius: Theme.radiusSm
                color: Theme.surfaceChip

                Text {
                    id: jmpTxt
                    anchors.centerIn: parent
                    text: "Open in Notch (" + root.notchTargetTab + ")"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.closeWindowRequested();
                        IslandState.openMode(root.notchTargetTab);
                    }
                }
            }
        }
    }
}
