import QtQuick
import QtQuick.Layouts
import "../config"

// Horizontal row of FilterChips backed by [{ id, label, icon, count }].
RowLayout {
    id: strip

    property var tabs: []
    property string activeId: ""
    property bool navFocused: false
    property color accentColor: Theme.accent

    signal selected(string tabId)

    spacing: 4

    Repeater {
        model: strip.tabs

        FilterChip {
            required property var modelData
            label: String(modelData && modelData.label ? modelData.label : "")
            icon: String(modelData && modelData.icon ? modelData.icon : "")
            count: (modelData && modelData.count !== undefined) ? Number(modelData.count) : -1
            selected: String(modelData && modelData.id ? modelData.id : "") === strip.activeId
            navFocused: strip.navFocused && selected
            accentColor: strip.accentColor
            onClicked: strip.selected(String(modelData && modelData.id ? modelData.id : ""))
        }
    }
}
