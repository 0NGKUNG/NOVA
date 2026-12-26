import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Minimal stage label + simple color bar with small "|" level dividers.
Item {
    id: pillBar

    property var efforts: []
    property string currentEffort: "medium"
    property bool ready: false

    signal effortPicked(string effort)

    readonly property var effList: NovaDaemon.asList(pillBar.efforts)
    readonly property int curIdx: {
        const cur = String(pillBar.currentEffort || "medium").toLowerCase();
        for (let i = 0; i < pillBar.effList.length; i++) {
            const it = String(pillBar.effList[i] || "").toLowerCase();
            if (it === cur || (cur === "med" && it === "medium")) return i;
        }
        return pillBar.effList.length > 1 ? 1 : 0;
    }
    readonly property real fillFraction: pillBar.effList.length > 0
        ? ((pillBar.curIdx + 1) / pillBar.effList.length)
        : 0.5
    readonly property int barWidth: Math.max(84, pillBar.effList.length * 28)

    width: row.implicitWidth
    implicitWidth: row.implicitWidth
    height: 24
    implicitHeight: 24

    Component.onCompleted: Qt.callLater(() => { pillBar.ready = true; })

    RowLayout {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8

        Text {
            Layout.preferredWidth: 36
            horizontalAlignment: Text.AlignRight
            Layout.alignment: Qt.AlignVCenter
            text: U.effortLabel(pillBar.currentEffort)
            color: U.effortColor(pillBar.currentEffort)
            font.family: Theme.fontUI
            font.pixelSize: 11
            font.weight: Font.DemiBold

            Behavior on color { ColorAnimation { duration: 150 } }
        }

        Item {
            id: barWrap
            Layout.preferredWidth: pillBar.barWidth
            Layout.preferredHeight: 16
            Layout.alignment: Qt.AlignVCenter

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 8
                radius: 4
                color: "#5206060c"
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                x: 0
                width: Math.max(8, barWrap.width * pillBar.fillFraction)
                height: 8
                radius: 4
                color: U.effortColor(pillBar.currentEffort)

                Behavior on width {
                    enabled: pillBar.ready
                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                }
                Behavior on color { ColorAnimation { duration: 160 } }
            }

            Repeater {
                model: Math.max(0, pillBar.effList.length - 1)
                delegate: Rectangle {
                    required property int index
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.round(barWrap.width * ((index + 1) / pillBar.effList.length)) - 1
                    width: 2
                    height: 10
                    radius: 1
                    color: "#eb11111b"
                }
            }

            MouseArea {
                anchors.fill: parent
                anchors.topMargin: -4
                anchors.bottomMargin: -4
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    const n = pillBar.effList.length;
                    if (n <= 0 || width <= 0) return;
                    const idx = Math.max(0, Math.min(n - 1, Math.floor((mouse.x / width) * n)));
                    pillBar.effortPicked(String(pillBar.effList[idx]));
                }
            }
        }
    }
}
