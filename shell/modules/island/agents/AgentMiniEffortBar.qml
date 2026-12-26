import QtQuick
import "AgentThemeUtils.js" as U

// Simple solid effort-colored bar with small "|" level dividers.
Item {
    id: bar

    property string effort: "medium"
    property int segments: 4
    property int barWidth: 36
    property int barHeight: 6

    readonly property int segCount: Math.max(2, bar.segments)
    readonly property real fillFraction: U.effortFillFraction(bar.effort, bar.segCount)
    readonly property color fillColor: U.effortColor(bar.effort)

    implicitWidth: bar.barWidth
    implicitHeight: bar.barHeight
    width: bar.barWidth
    height: bar.barHeight

    Rectangle {
        anchors.fill: parent
        radius: Math.max(2, Math.floor(bar.barHeight / 2))
        color: "#2c313c"
        clip: true

        Rectangle {
            width: Math.max(bar.barHeight, Math.round(parent.width * bar.fillFraction))
            height: parent.height
            radius: Math.max(2, Math.floor(bar.barHeight / 2))
            color: bar.fillColor

            Behavior on width { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 150 } }
        }

        Repeater {
            model: bar.segCount - 1
            delegate: Rectangle {
                required property int index
                x: Math.round((parent.width * (index + 1)) / bar.segCount)
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: Math.max(4, bar.barHeight)
                color: "#cc0e0e18"
            }
        }
    }
}
