import QtQuick
import QtQuick.Layouts
import "../config"

// Reusable auto-growing multiline composer box with cursor-follow scrolling.
Item {
    id: frame

    property alias text: editor.text
    property string placeholder: "Message…"
    property int minHeight: 28
    property int maxHeight: 96
    property alias inputItem: editor

    signal submitted()
    signal keyPressed(var event)

    function focusInput() {
        editor.forceActiveFocus();
    }

    function clear() {
        editor.text = "";
    }

    function insertAtCursor(str) {
        editor.insert(editor.cursorPosition, String(str || ""));
    }

    implicitHeight: Math.min(frame.maxHeight, Math.max(frame.minHeight, editor.contentHeight + 10))
    height: implicitHeight

    Flickable {
        id: flick
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: Math.max(height, editor.contentHeight + 10)
        boundsBehavior: Flickable.StopAtBounds

        TextEdit {
            id: editor
            width: flick.width
            y: 4
            color: Theme.textPrimary
            selectionColor: Theme.selectionBg
            selectedTextColor: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 13
            wrapMode: TextEdit.Wrap
            selectByMouse: true

            onCursorRectangleChanged: {
                const top = editor.y + editor.cursorRectangle.y;
                const bot = top + editor.cursorRectangle.height;
                if (top < flick.contentY) {
                    flick.contentY = Math.max(0, top - 4);
                } else if (bot > flick.contentY + flick.height) {
                    flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height), bot - flick.height + 6);
                }
            }

            Keys.onPressed: event => frame.keyPressed(event)
        }

        Text {
            visible: editor.text.length === 0
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: 4
            text: frame.placeholder
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 12
            elide: Text.ElideRight
        }
    }
}
