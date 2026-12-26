import QtQuick
import QtQuick.Layouts
import "../config"

// Unified frosted search/filter input with clear button & standard keyboard signals.
Rectangle {
    id: field

    property string placeholder: "Search…"
    property string icon: Icons.search
    property alias text: input.text
    property bool clearable: true
    property int inputHeight: 28
    property alias inputItem: input

    signal edited(string value)
    signal submitted(string value)
    signal escapePressed()
    signal upPressed()
    signal downPressed()

    function focusInput() {
        input.forceActiveFocus();
    }

    function clear() {
        input.text = "";
        field.edited("");
    }

    implicitHeight: field.inputHeight
    height: field.inputHeight
    radius: Theme.radiusMd
    color: Theme.surfaceRecessed

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 9
        anchors.rightMargin: 6
        spacing: 6

        Text {
            visible: field.icon.length > 0
            text: field.icon
            color: input.activeFocus ? Theme.accent : Theme.textMuted
            font.family: Theme.fontIcon
            font.pixelSize: 12
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            TextInput {
                id: input
                anchors.fill: parent
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.textPrimary
                selectionColor: Theme.selectionBg
                selectedTextColor: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 11
                clip: true

                onTextEdited: field.edited(input.text)
                onAccepted: field.submitted(input.text)

                Keys.onEscapePressed: event => {
                    event.accepted = true;
                    field.escapePressed();
                }
                Keys.onUpPressed: event => {
                    event.accepted = true;
                    field.upPressed();
                }
                Keys.onDownPressed: event => {
                    event.accepted = true;
                    field.downPressed();
                }
            }

            Text {
                anchors.fill: parent
                verticalAlignment: Text.AlignVCenter
                visible: input.text.length === 0
                text: field.placeholder
                color: Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 11
                elide: Text.ElideRight
            }
        }

        HoverActionIcon {
            visible: field.clearable && input.text.length > 0
            glyph: Icons.close
            size: 18
            iconSize: 12
            onClicked: {
                field.clear();
                field.focusInput();
            }
        }
    }
}
