import QtQuick
import QtQuick.Layouts
import "../config"

// Reusable searchable modal list drawer built on DrawerShell.
// Automatically clamps selectedIndex on shrink and scrolls selection into view.
DrawerShell {
    id: drawer

    property string placeholder: "Filter…"
    property var model: []
    property Component delegate: null
    property int rowHeight: 32
    property int maxListHeight: 220
    property int selectedIndex: 0
    readonly property string filterText: searchField.text
    readonly property int count: listView.count

    signal activated(int index)
    signal filterChanged(string value)

    function focusDrawer() {
        searchField.focusInput();
    }

    function ensureSelectionVisible() {
        if (drawer.selectedIndex >= 0 && drawer.selectedIndex < listView.count) {
            listView.positionViewAtIndex(drawer.selectedIndex, ListView.Contain);
        }
    }

    onSelectedIndexChanged: drawer.ensureSelectionVisible()

    implicitHeight: Math.min(
        drawer.maxListHeight + 64,
        34 + 34 + Math.max(drawer.rowHeight, listView.count * drawer.rowHeight)
    )

    IslandSearchField {
        id: searchField
        Layout.fillWidth: true
        placeholder: drawer.placeholder
        onEdited: value => {
            drawer.selectedIndex = 0;
            listView.positionViewAtBeginning();
            drawer.filterChanged(value);
        }
        onEscapePressed: drawer.closeRequested()
        onUpPressed: {
            if (listView.count === 0) return;
            drawer.selectedIndex = Math.max(0, drawer.selectedIndex - 1);
        }
        onDownPressed: {
            if (listView.count === 0) return;
            drawer.selectedIndex = Math.min(listView.count - 1, drawer.selectedIndex + 1);
        }
        onSubmitted: {
            if (listView.count > 0 && drawer.selectedIndex >= 0 && drawer.selectedIndex < listView.count) {
                drawer.activated(drawer.selectedIndex);
            }
        }
    }

    ListView {
        id: listView
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(drawer.maxListHeight, Math.max(drawer.rowHeight, listView.count * drawer.rowHeight))
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: drawer.model
        delegate: drawer.delegate

        onCountChanged: {
            if (count === 0) {
                drawer.selectedIndex = 0;
            } else if (drawer.selectedIndex >= count) {
                drawer.selectedIndex = count - 1;
            }
        }
    }
}
