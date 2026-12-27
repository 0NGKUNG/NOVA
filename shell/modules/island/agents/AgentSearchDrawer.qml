import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Shared borderless searchable drawer shell reused by /projects, /resume, and @file picker.
ColumnLayout {
    id: drawer

    property string title: ""
    property string hintText: "↑↓ select · ↵ open · Esc"
    property string placeholderText: "Filter..."
    property string emptyText: "No matches"
    property var model: []
    property int selectedIndex: 0
    property int rowHeight: 34
    property int maxListHeight: 224
    property Component delegate: null
    property string filterText: searchInput.text
    property alias listView: list
    property alias inputItem: searchInput

    signal accepted(int index)
    signal escaped()
    signal filterEdited(string text)
    signal extraKeyPressed(var event)

    spacing: 6

    function focusInput() {
        searchInput.forceActiveFocus();
    }

    function ensureSelectionVisible() {
        if (drawer.selectedIndex >= 0 && drawer.selectedIndex < list.count) {
            list.positionViewAtIndex(drawer.selectedIndex, ListView.Contain);
        }
    }

    // Header
    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: 4
        Layout.rightMargin: 4
        spacing: 8

        Text {
            text: drawer.title
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 10
            font.weight: Font.DemiBold
        }

        Item { Layout.fillWidth: true }

        Text {
            text: drawer.hintText
            color: Theme.textDim
            font.family: Theme.fontIcon
            font.pixelSize: 9
        }
    }

    // Search input
    Rectangle {
        Layout.fillWidth: true
        height: 30
        radius: 8
        color: Theme.surfaceRecessed

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: 8

            Text {
                text: "󰍉"
                color: Theme.textMuted
                font.family: Theme.fontIcon
                font.pixelSize: 12
            }

            Item {
                Layout.fillWidth: true
                height: 20

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: searchInput.text.length === 0
                    text: drawer.placeholderText
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }

                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.textPrimary
                    selectionColor: Theme.selectionBg
                    selectedTextColor: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    clip: true
                    onTextChanged: {
                        drawer.selectedIndex = 0;
                        drawer.filterEdited(text);
                    }
                    Keys.onPressed: event => {
                        // Alt+1..8 switches main Island tabs cleanly
                        if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
                            const num = event.key - Qt.Key_1;
                            if (num >= 0 && num < 8 && typeof IslandState !== "undefined") {
                                IslandState.selectTabIndex(num);
                                event.accepted = true;
                                return;
                            }
                        }
                        if (event.key === Qt.Key_Down) {
                            const count = list.count;
                            if (count > 0 && drawer.selectedIndex < count - 1) {
                                drawer.selectedIndex++;
                                drawer.ensureSelectionVisible();
                            }
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Up) {
                            if (drawer.selectedIndex > 0) {
                                drawer.selectedIndex--;
                                drawer.ensureSelectionVisible();
                            }
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            if (list.count > 0) drawer.accepted(Math.max(0, Math.min(list.count - 1, drawer.selectedIndex)));
                            else drawer.accepted(-1);
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Escape) {
                            drawer.escaped();
                            event.accepted = true;
                            return;
                        }
                        drawer.extraKeyPressed(event);
                    }
                }
            }

            Text {
                visible: searchInput.text.length > 0
                text: "×"
                color: clearMouse.containsMouse ? Theme.textPrimary : Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 13

                MouseArea {
                    id: clearMouse
                    anchors.fill: parent
                    anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        searchInput.text = "";
                        searchInput.forceActiveFocus();
                    }
                }
            }
        }
    }

    // Empty state
    Text {
        visible: list.count === 0
        Layout.fillWidth: true
        Layout.topMargin: 8
        Layout.bottomMargin: 8
        horizontalAlignment: Text.AlignHCenter
        text: drawer.emptyText
        color: Theme.textDim
        font.family: Theme.fontUI
        font.pixelSize: 11
    }

    // Results list
    ListView {
        id: list
        visible: list.count > 0
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(drawer.maxListHeight, Math.max(drawer.rowHeight, list.count * (drawer.rowHeight + 2)))
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        model: drawer.model
        delegate: drawer.delegate
    }
}
