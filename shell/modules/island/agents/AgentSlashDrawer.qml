import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Flush inline "/" command & skill palette with AGY / Skill / Tab badges.
// Uses Item root + deterministic item-count height so first open never collapses.
Item {
    id: slashDrawer

    required property var controller
    property string title: "Commands & Skills"
    property int maxListHeight: 178
    property var items: []
    property int selectedIndex: 0

    readonly property var normalizedItems: AgentService.asList(slashDrawer.items)
    readonly property int listPreferredHeight: Math.min(slashDrawer.maxListHeight, Math.max(30, slashDrawer.normalizedItems.length * 30))

    implicitHeight: Math.min(slashDrawer.maxListHeight + 32, Math.max(16, headerRow.implicitHeight) + 8 + slashDrawer.listPreferredHeight)

    function badgeColor(badge) {
        const b = String(badge || "AGY");
        if (b === "Skill" || b === "Voice") return Theme.mauve;
        if (b === "Tab" || b === "Chat") return Theme.textDim;
        return Theme.accent;
    }

    function badgeBg(badge) {
        const b = String(badge || "AGY");
        if (b === "Skill" || b === "Voice") return Theme.alpha(Theme.mauve, 0.12);
        if (b === "Tab" || b === "Chat") return Theme.surfaceDivider;
        return Theme.alpha(Theme.accent, 0.12);
    }

    onSelectedIndexChanged: {
        if (slashDrawer.selectedIndex >= 0 && slashDrawer.selectedIndex < slashList.count) {
            slashList.positionViewAtIndex(slashDrawer.selectedIndex, ListView.Contain);
        }
    }

    ColumnLayout {
        id: slashCol
        anchors.fill: parent
        spacing: 4

    RowLayout {
        id: headerRow
        Layout.fillWidth: true
        Layout.leftMargin: 4
        Layout.rightMargin: 4

        Text {
            text: slashDrawer.title
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 10
            font.weight: Font.DemiBold
        }

        Item { Layout.fillWidth: true }

        Text {
            text: "↑↓ · Tab/↵ · Esc"
            color: Theme.textDim
            font.family: Theme.fontIcon
            font.pixelSize: 9
        }
    }

    Text {
        visible: slashList.count === 0
        Layout.fillWidth: true
        Layout.topMargin: 6
        Layout.bottomMargin: 6
        horizontalAlignment: Text.AlignHCenter
        text: "No matching command"
        color: Theme.textDim
        font.family: Theme.fontUI
        font.pixelSize: 11
    }

    ListView {
        id: slashList
        visible: slashList.count > 0
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: slashDrawer.listPreferredHeight
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        model: slashDrawer.normalizedItems

        delegate: Rectangle {
            required property var modelData
            required property int index
            readonly property bool kbSelected: index === slashDrawer.selectedIndex

            width: slashList.width
            height: 28
            radius: 7
            color: kbSelected
                ? Theme.islandPill
                : (sMouse.containsMouse ? Theme.glassPillHover : "transparent")

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 8
                spacing: 8

                Text {
                    Layout.preferredWidth: 136
                    text: "/" + String((modelData && modelData.id) || "")
                    color: parent.parent.kbSelected ? Theme.accent : Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: String((modelData && modelData.desc) || "")
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }

                Rectangle {
                    height: 16
                    radius: 4
                    implicitWidth: bTxt.implicitWidth + 8
                    color: slashDrawer.badgeBg(modelData ? modelData.badge : "AGY")
                    Text {
                        id: bTxt
                        anchors.centerIn: parent
                        text: String((modelData && modelData.badge) || "AGY")
                        color: slashDrawer.badgeColor(modelData ? modelData.badge : "AGY")
                        font.family: Theme.fontIcon
                        font.pixelSize: 9
                    }
                }
            }

            MouseArea {
                id: sMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (slashDrawer.controller && typeof slashDrawer.controller.executeSlashItem === "function") {
                        slashDrawer.controller.executeSlashItem(modelData);
                    }
                }
            }
        }
    }
    }
}
