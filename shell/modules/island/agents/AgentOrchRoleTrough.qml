import QtQuick
import "../../../config"
import "AgentThemeUtils.js" as U

// Reusable inline Orchestrator role trough: [RoleName | EffortLabel [===|===|===|---]]
Rectangle {
    id: trough

    property string roleLabel: ""
    property color accentColor: Theme.accent
    property bool modelFocused: false
    property bool effortFocused: false
    property string currentEffort: "high"
    property int segments: 4

    signal modelClicked()
    signal effortClicked()

    implicitWidth: row.implicitWidth + 6
    height: 26
    radius: 7
    color: Theme.surfaceRecessed

    Row {
        id: row
        x: 3
        y: 3
        height: 20
        spacing: 2

        Rectangle {
            width: modelTxt.implicitWidth + 14
            height: 20
            radius: 5
            color: trough.modelFocused
                ? Theme.islandPillHover
                : (modMouse.containsMouse ? Theme.glassPillHover : "transparent")

            Text {
                id: modelTxt
                anchors.centerIn: parent
                text: trough.roleLabel
                color: trough.modelFocused ? trough.accentColor : Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: trough.modelFocused ? Font.DemiBold : Font.Medium
            }

            Rectangle {
                visible: trough.modelFocused
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(18, parent.width - 10)
                height: 2
                radius: 1
                color: trough.accentColor
            }

            MouseArea {
                id: modMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: trough.modelClicked()
            }
        }

        Rectangle {
            width: effInner.implicitWidth + 14
            height: 20
            radius: 5
            color: trough.effortFocused
                ? Theme.islandPillHover
                : (effMouse.containsMouse ? Theme.glassPillHover : "transparent")

            Row {
                id: effInner
                anchors.centerIn: parent
                spacing: 6

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: U.effortLabel(trough.currentEffort)
                    color: Theme.effortColor(trough.currentEffort)
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    Behavior on color { ColorAnimation { duration: 150 } }
                }

                AgentEffortGauge {
                    variant: "mini"
                    anchors.verticalCenter: parent.verticalCenter
                    effort: trough.currentEffort
                    segments: trough.segments
                    barWidth: 36
                    barHeight: 6
                }
            }

            Rectangle {
                visible: trough.effortFocused
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(18, parent.width - 10)
                height: 2
                radius: 1
                color: Theme.effortColor(trough.currentEffort)
            }

            MouseArea {
                id: effMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: trough.effortClicked()
            }
        }
    }
}
