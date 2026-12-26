import QtQuick
import QtQuick.Layouts
import "../config"

// Reusable 36px top tab bar shared by ChatTab & AgentsTab.
// tabs: [{ id: string, title: string, live: bool, closable: bool }]
RowLayout {
    id: bar

    property string badgeText: ""
    property color badgeColor: Theme.accent
    property var tabs: []
    property string activeId: ""
    property bool navFocused: false
    property string toastText: ""
    property bool showNewButton: true
    property bool showHistoryButton: true
    property bool historyOpen: false

    signal tabSelected(string tabId)
    signal tabClosed(string tabId)
    signal newClicked()
    signal historyToggled()

    implicitHeight: 36
    spacing: 6

    BadgePill {
        visible: bar.badgeText.length > 0
        text: bar.badgeText
        tone: "accent"
        mono: true
    }

    Flickable {
        id: tabsFlick
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        contentWidth: tabsRow.implicitWidth
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds

        WheelHandler {
            onWheel: event => {
                const delta = event.angleDelta.x !== 0 ? event.angleDelta.x : event.angleDelta.y;
                tabsFlick.contentX = Math.max(
                    0,
                    Math.min(
                        Math.max(0, tabsFlick.contentWidth - tabsFlick.width),
                        tabsFlick.contentX - delta * 0.5
                    )
                );
                event.accepted = true;
            }
        }

        Row {
            id: tabsRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4

            Repeater {
                model: bar.tabs

                Rectangle {
                    id: tabChip
                    required property var modelData
                    required property int index
                    readonly property string tid: String(modelData && modelData.id ? modelData.id : "")
                    readonly property bool isActive: tid === bar.activeId
                    readonly property bool isLive: !!(modelData && modelData.live)
                    readonly property bool canClose: modelData && modelData.closable !== false

                    implicitWidth: Math.min(180, innerRow.implicitWidth + 16)
                    height: 24
                    radius: Theme.radiusSm
                    color: tabChip.isActive
                        ? Theme.islandPill
                        : (tabMouse.containsMouse ? Theme.glassPillHover : "transparent")

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }

                    RowLayout {
                        id: innerRow
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 6
                        spacing: 5

                        Rectangle {
                            visible: tabChip.isLive
                            width: 6
                            height: 6
                            radius: 3
                            color: Theme.accent
                        }

                        Text {
                            Layout.fillWidth: true
                            text: String(tabChip.modelData && tabChip.modelData.title ? tabChip.modelData.title : "Tab")
                            color: tabChip.isActive ? Theme.textPrimary : Theme.textSubtext0
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: tabChip.isActive ? Font.DemiBold : Font.Normal
                            elide: Text.ElideRight
                        }

                        // Fixed slot width avoids ~9px jitter when swapping index <-> close button
                        Item {
                            Layout.preferredWidth: 16
                            Layout.preferredHeight: 16

                            Text {
                                visible: !tabMouse.containsMouse && index < 9
                                anchors.centerIn: parent
                                text: String(index + 1)
                                color: Theme.textDim
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }

                            HoverActionIcon {
                                visible: tabMouse.containsMouse && tabChip.canClose
                                anchors.centerIn: parent
                                glyph: Icons.close
                                size: 16
                                iconSize: 11
                                danger: true
                                onClicked: bar.tabClosed(tabChip.tid)
                            }
                        }
                    }

                    Rectangle {
                        visible: tabChip.isActive
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        height: 2
                        radius: 1
                        color: bar.navFocused ? bar.badgeColor : Theme.alpha(bar.badgeColor, 0.7)
                    }

                    MouseArea {
                        id: tabMouse
                        anchors.fill: parent
                        z: -1
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bar.tabSelected(tabChip.tid)
                    }
                }
            }
        }
    }

    Rectangle {
        visible: bar.toastText.length > 0
        Layout.maximumWidth: 200
        implicitWidth: Math.min(200, toastLbl.implicitWidth + 14)
        implicitHeight: 20
        radius: Theme.radiusXs
        color: Theme.surfaceChip
        clip: true

        Text {
            id: toastLbl
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width - 12)
            text: bar.toastText
            color: Theme.textSecondary
            font.family: Theme.fontUI
            font.pixelSize: 10
            elide: Text.ElideRight
        }
    }

    HoverActionIcon {
        visible: bar.showNewButton
        glyph: Icons.plus
        size: 24
        iconSize: 13
        onClicked: bar.newClicked()
    }

    HoverActionIcon {
        visible: bar.showHistoryButton
        glyph: Icons.clock
        size: 24
        iconSize: 12
        active: bar.historyOpen
        onClicked: bar.historyToggled()
    }
}
