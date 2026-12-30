import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Flush inline "@" workspace file mention picker powered by /api/workspace/files.
// Uses Item root so explicit implicitHeight is not overwritten by ColumnLayout.
Item {
    id: fileDrawer

    required property var controller
    property string query: ""
    property var files: []
    property bool loading: false
    property int selectedIndex: 0
    property bool _alive: true

    Component.onDestruction: fileDrawer._alive = false

    implicitHeight: Math.min(230, Math.max(16, headerRow.implicitHeight) + 8 + Math.max(28, fileDrawer.files.length > 0 ? fileDrawer.files.length * 28 : 28))

    function refresh(q) {
        fileDrawer.loading = true;
        AgentService.searchWorkspaceFiles(q, res => {
            if (!fileDrawer || !fileDrawer._alive) return;
            fileDrawer.loading = false;
            if (res && res.ok) {
                fileDrawer.files = AgentService.asList(res.files);
            } else {
                fileDrawer.files = [];
            }
        });
    }

    onQueryChanged: fetchTimer.restart()
    Component.onCompleted: fileDrawer.refresh(fileDrawer.query)

    Timer {
        id: fetchTimer
        interval: 90
        onTriggered: fileDrawer.refresh(fileDrawer.query)
    }

    onSelectedIndexChanged: {
        if (fileDrawer.selectedIndex >= 0 && fileDrawer.selectedIndex < fileList.count) {
            fileList.positionViewAtIndex(fileDrawer.selectedIndex, ListView.Contain);
        }
    }

    ColumnLayout {
        id: fileCol
        anchors.fill: parent
        spacing: 4

    RowLayout {
        id: headerRow
        Layout.fillWidth: true
        Layout.leftMargin: 4
        Layout.rightMargin: 4

        Text {
            text: "Mention file" + (fileDrawer.query ? (" · @" + fileDrawer.query) : "")
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 10
            font.weight: Font.DemiBold
        }

        Item { Layout.fillWidth: true }

        Text {
            text: fileDrawer.loading ? "Searching..." : "↑↓ · Tab/↵ · Esc"
            color: Theme.textDim
            font.family: Theme.fontIcon
            font.pixelSize: 9
        }
    }

    Text {
        visible: fileList.count === 0
        Layout.fillWidth: true
        Layout.topMargin: 6
        Layout.bottomMargin: 6
        horizontalAlignment: Text.AlignHCenter
        text: fileDrawer.loading ? "Loading workspace files..." : "No matching files"
        color: Theme.textDim
        font.family: Theme.fontUI
        font.pixelSize: 11
    }

    ListView {
        id: fileList
        visible: fileList.count > 0
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: Math.min(198, Math.max(28, fileList.count * 28))
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        model: fileDrawer.files

        delegate: Rectangle {
            required property var modelData
            required property int index
            readonly property bool kbSelected: index === fileDrawer.selectedIndex
            readonly property string fpath: String(modelData || "")

            width: fileList.width
            height: 26
            radius: 6
            color: kbSelected
                ? Theme.islandPill
                : (fMouse.containsMouse ? Theme.glassPillHover : "transparent")

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 8

                Text {
                    text: "󰈔"
                    color: parent.parent.kbSelected ? Theme.accent : Theme.textMuted
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                }

                Text {
                    text: U.basename(parent.parent.fpath)
                    color: parent.parent.kbSelected ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                    font.weight: parent.parent.kbSelected ? Font.DemiBold : Font.Normal
                }

                Text {
                    Layout.fillWidth: true
                    text: parent.parent.fpath
                    color: Theme.textDim
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                    elide: Text.ElideLeft
                }
            }

            MouseArea {
                id: fMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: fileDrawer.controller.insertFileMention(parent.fpath)
            }
        }
    }
    }
}
