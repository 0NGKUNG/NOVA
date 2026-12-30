import QtQuick
import QtQuick.Layouts
import "../config"

// Base drawer chrome + centralized Escape / Alt+1..8 keyboard router.
// Uses Item root so subclasses can override implicitHeight without ColumnLayout overwriting it.
Item {
    id: shell

    property string title: ""
    property string hintText: ""
    property bool empty: false
    property string emptyText: "Nothing here yet"
    property bool acceptsFocus: true
    default property alias contentData: bodySlot.data
    property alias headerExtra: headerExtraSlot.data

    implicitHeight: shellLayout.implicitHeight

    signal closeRequested()
    signal tabSwitchRequested(int index)
    signal keyPressed(var event)

    function focusDrawer() {
        if (shell.acceptsFocus) keyHost.forceActiveFocus();
    }

    ColumnLayout {
        id: shellLayout
        anchors.fill: parent
        spacing: 6

    RowLayout {
        id: headerRow
        visible: shell.title.length > 0 || shell.hintText.length > 0 || headerExtraSlot.children.length > 0
        Layout.fillWidth: true
        spacing: 8

        Text {
            visible: shell.title.length > 0
            text: shell.title
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 11
            font.weight: Font.DemiBold
        }

        RowLayout {
            id: headerExtraSlot
            spacing: 4
        }

        Item { Layout.fillWidth: true }

        Text {
            visible: shell.hintText.length > 0
            text: shell.hintText
            color: Theme.textDim
            font.family: Theme.fontMono
            font.pixelSize: 9
        }
    }

    FocusScope {
        id: keyHost
        Layout.fillWidth: true
        Layout.fillHeight: true
        implicitHeight: bodySlot.implicitHeight

        Keys.onPressed: event => {
            if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
                if (event.key >= Qt.Key_1 && event.key <= Qt.Key_8) {
                    shell.tabSwitchRequested(event.key - Qt.Key_1);
                    event.accepted = true;
                    return;
                }
            }
            if (event.key === Qt.Key_Escape) {
                shell.closeRequested();
                event.accepted = true;
                return;
            }
            shell.keyPressed(event);
        }

        ColumnLayout {
            id: bodySlot
            anchors.fill: parent
            visible: !shell.empty
            spacing: 4
        }

        Text {
            visible: shell.empty
            anchors.centerIn: parent
            text: shell.emptyText
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 11
        }
    }
    }
}
