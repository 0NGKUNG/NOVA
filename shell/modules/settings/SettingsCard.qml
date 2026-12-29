import QtQuick
import QtQuick.Layouts
import "../../config"

// Elevated frosted-glass Settings card with clean header and optional right-side controls.
Rectangle {
    id: card

    property string title: ""
    property string subtitle: ""
    default property alias content: bodyCol.data
    property alias headerRight: headerRightSlot.data

    Layout.fillWidth: true
    implicitHeight: innerCol.implicitHeight + 36
    radius: 14
    color: Theme.surfaceCard
    border.width: 1
    border.color: Theme.alpha(Theme.textPrimary, 0.06)

    ColumnLayout {
        id: innerCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 18
        spacing: 14

        RowLayout {
            visible: card.title.length > 0 || card.subtitle.length > 0 || headerRightSlot.children.length > 0
            Layout.fillWidth: true
            spacing: 12

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3

                Text {
                    visible: card.title.length > 0
                    Layout.fillWidth: true
                    text: card.title
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                Text {
                    visible: card.subtitle.length > 0
                    Layout.fillWidth: true
                    text: card.subtitle
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    wrapMode: Text.Wrap
                    lineHeight: 1.3
                }
            }

            RowLayout {
                id: headerRightSlot
                Layout.alignment: Qt.AlignVCenter
                spacing: 8
            }
        }

        ColumnLayout {
            id: bodyCol
            Layout.fillWidth: true
            spacing: 12
        }
    }
}
