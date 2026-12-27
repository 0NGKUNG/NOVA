import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Lazy-loaded native PipeWire audio output switcher.
Item {
    id: soundOverlay

    ListView {
        id: soundList
        anchors.fill: parent
        spacing: Theme.spaceXs
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: AudioService.audioSinks

        delegate: Rectangle {
            id: sinkRow
            required property var modelData
            readonly property bool isActive: sinkRow.modelData && sinkRow.modelData.name === AudioService.defaultSinkName

            width: soundList.width
            height: 42
            radius: 9
            color: sinkRow.isActive
                ? Theme.alpha(Theme.cyan, 0.16)
                : (sinkRowMouse.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.textPrimary, 0.07))
            border.width: 0

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 9

                Text {
                    Layout.minimumWidth: 16
                    Layout.preferredWidth: 16
                    Layout.maximumWidth: 16
                    horizontalAlignment: Text.AlignHCenter
                    text: AudioService.audioSinkIcon(sinkRow.modelData)
                    color: sinkRow.isActive ? Theme.cyan : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 14
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        text: String((sinkRow.modelData && sinkRow.modelData.label) || "Output")
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: sinkRow.isActive ? Font.Bold : Font.Medium
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: sinkRow.isActive ? "Active output" : String((sinkRow.modelData && sinkRow.modelData.description) || "")
                        color: sinkRow.isActive ? Theme.cyan : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }
                }

                Text {
                    visible: sinkRow.isActive
                    text: "✓"
                    color: Theme.cyan
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Bold
                }
            }

            MouseArea {
                id: sinkRowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: AudioService.setDefaultAudioSink(sinkRow.modelData.name)
            }
        }
    }

    Text {
        anchors.centerIn: parent
        visible: AudioService.audioSinks.length === 0
        text: "No audio outputs found"
        color: Theme.textMuted
        font.family: Theme.fontUI
        font.pixelSize: 11
    }
}
