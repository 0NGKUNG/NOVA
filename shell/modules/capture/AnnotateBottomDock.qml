import QtQuick
import "../../config"
import "AnnotateDraw.js" as AnnotateDraw

// Slim flat bottom tip pill for CaptureAnnotateWindow (no nested keycap boxes).
Rectangle {
    id: bottomDock

    property string tool: "arrow"
    property color activeColor: Theme.red
    property real srcW: 1280
    property real srcH: 720

    opacity: 0.0
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: 14
    height: 24
    width: annDockRow.implicitWidth + 20
    radius: Theme.radiusPill
    color: Theme.alpha(Theme.glassPanel, 0.88)

    Row {
        id: annDockRow
        anchors.centerIn: parent
        spacing: 8

        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 5

            Rectangle {
                visible: bottomDock.tool !== "blur"
                anchors.verticalCenter: parent.verticalCenter
                width: 6
                height: 6
                radius: 3
                color: bottomDock.activeColor
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: AnnotateDraw.toolLabel(bottomDock.tool)
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.DemiBold
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Math.round(bottomDock.srcW) + "×" + Math.round(bottomDock.srcH)
                color: Theme.textSubtle
                font.family: Theme.fontMono
                font.pixelSize: 10
            }
        }

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 1
            height: 10
            color: Theme.alpha(Theme.textPrimary, 0.14)
        }

        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7

            Repeater {
                model: [
                    { key: "1–6",    label: "Tools" },
                    { key: "[ ]",    label: "Size" },
                    { key: "Ctrl+Z", label: "Undo" },
                    { key: "Ctrl+S", label: "Save" },
                    { key: "Esc",    label: "Close" }
                ]
                delegate: Row {
                    id: annKeyEntry
                    required property int index
                    required property var modelData
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    Text {
                        visible: annKeyEntry.index > 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: "·"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: annKeyEntry.modelData.key
                        color: Theme.textPrimary
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: annKeyEntry.modelData.label
                        color: Theme.textSubtle
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }
                }
            }
        }
    }
}
