import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Flush inline /diff drawer: lists all changed files in the active session with
// expandable unified diff viewer, per-file Undo/Revert, and Open in Editor.
Item {
    id: diffDrawer

    required property var controller
    property var session: null
    property int selectedIndex: 0
    property bool viewerOpen: true
    property bool _alive: true

    Component.onDestruction: diffDrawer._alive = false

    readonly property var diffsList: U.dedupeDiffs(diffDrawer.session)
    readonly property string conversationId: diffDrawer.session ? String(diffDrawer.session.conversationId || "") : ""
    readonly property string workspacePath: diffDrawer.session ? String(diffDrawer.session.workspacePath || AgentService.effectiveWorkspacePath) : AgentService.effectiveWorkspacePath
    readonly property var activeDiff: (diffDrawer.diffsList.length > 0 && diffDrawer.selectedIndex >= 0 && diffDrawer.selectedIndex < diffDrawer.diffsList.length)
        ? diffDrawer.diffsList[diffDrawer.selectedIndex]
        : null

    implicitHeight: diffDrawer.diffsList.length === 0 ? 78 : Math.min(300, 62 + Math.min(92, diffDrawer.diffsList.length * 28) + (diffDrawer.viewerOpen && diffDrawer.activeDiff && diffDrawer.activeDiff.unifiedDiff ? 146 : 0))

    function focusModal() {
        diffKeyHost.forceActiveFocus();
    }

    function revertActive() {
        if (!diffDrawer.activeDiff || diffDrawer.activeDiff.reverted || !diffDrawer.conversationId) return;
        const fp = String(diffDrawer.activeDiff.filePath || "");
        AgentService.revertSessionDiff(diffDrawer.conversationId, fp, res => {
            if (!diffDrawer || !diffDrawer._alive) return;
            if (res && res.ok) diffDrawer.controller.showCliToast(res.message || ("Reverted " + U.basename(fp)));
            else diffDrawer.controller.showCliToast((res && res.error) ? String(res.error) : "Could not revert");
        });
    }

    function openActive() {
        if (!diffDrawer.activeDiff) return;
        AgentService.openInEditor(String(diffDrawer.activeDiff.filePath || ""), Number(diffDrawer.activeDiff.startLine || 0), res => {
            if (!diffDrawer || !diffDrawer._alive) return;
            if (res && res.ok) diffDrawer.controller.showCliToast("Opened in editor");
        });
    }

    FocusScope {
        id: diffKeyHost
        width: 0
        height: 0
        focus: true

        Keys.onPressed: event => {
            if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
                const num = event.key - Qt.Key_1;
                if (num >= 0 && num < 8 && typeof IslandState !== "undefined") {
                    IslandState.selectTabIndex(num);
                    event.accepted = true;
                    return;
                }
            }
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                const n = diffDrawer.diffsList.length;
                if (n > 0) {
                    const next = Math.max(0, Math.min(n - 1, diffDrawer.selectedIndex + (event.key === Qt.Key_Down ? 1 : -1)));
                    diffDrawer.selectedIndex = next;
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                diffDrawer.viewerOpen = !diffDrawer.viewerOpen;
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_U) {
                diffDrawer.revertActive();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_O) {
                diffDrawer.openActive();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Escape) {
                diffDrawer.controller.closePopover();
                event.accepted = true;
                return;
            }
            if (U.isNavKey(event.key)) event.accepted = true;
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: 8
        anchors.bottomMargin: 8
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                text: "Changed Files (" + diffDrawer.diffsList.length + ")"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.DemiBold
            }

            Item { Layout.fillWidth: true }

            Text {
                text: "↑↓ file · Space diff · U undo · O open · Esc"
                color: Theme.textDim
                font.family: Theme.fontIcon
                font.pixelSize: 9
            }
        }

        Text {
            visible: diffDrawer.diffsList.length === 0
            Layout.fillWidth: true
            Layout.topMargin: 8
            Layout.bottomMargin: 8
            horizontalAlignment: Text.AlignHCenter
            text: "No modified files in this session yet"
            color: Theme.textDim
            font.family: Theme.fontUI
            font.pixelSize: 11
        }

        ListView {
            visible: diffDrawer.diffsList.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(92, diffDrawer.diffsList.length * 28)
            clip: true
            spacing: 2
            boundsBehavior: Flickable.StopAtBounds
            model: diffDrawer.diffsList

            delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property bool kbSelected: index === diffDrawer.selectedIndex
                readonly property bool isRev: !!(modelData && modelData.reverted)
                readonly property string fp: String((modelData && modelData.filePath) || "")

                width: parent ? parent.width : 0
                height: 26
                radius: 6
                color: kbSelected ? Theme.islandPill : (dfMouse.containsMouse ? Theme.glassPillHover : "transparent")

                MouseArea {
                    id: dfMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        diffDrawer.selectedIndex = index;
                        diffDrawer.viewerOpen = true;
                        diffKeyHost.forceActiveFocus();
                    }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 6
                    spacing: 7

                    Text {
                        text: "󰈔"
                        color: parent.parent.isRev ? Theme.textDim : Theme.accent
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }

                    Text {
                        Layout.fillWidth: true
                        text: U.relPath(parent.parent.fp, diffDrawer.workspacePath)
                        color: parent.parent.isRev ? Theme.textDim : Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                        font.strikeout: parent.parent.isRev
                        elide: Text.ElideLeft
                    }

                    Text {
                        visible: Number((modelData && modelData.addedLines) || 0) > 0
                        text: "+" + Number(modelData.addedLines)
                        color: Theme.green
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                    }

                    Text {
                        visible: Number((modelData && modelData.removedLines) || 0) > 0
                        text: "-" + Number(modelData.removedLines)
                        color: Theme.red
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                    }

                    Rectangle {
                        visible: parent.parent.isRev
                        height: 16
                        radius: 4
                        implicitWidth: rvTxt.implicitWidth + 8
                        color: Theme.successTint
                        Text {
                            id: rvTxt
                            anchors.centerIn: parent
                            text: "Reverted"
                            color: Theme.green
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                        }
                    }

                    Rectangle {
                        visible: !parent.parent.isRev && diffDrawer.conversationId.length > 0
                        height: 16
                        radius: 4
                        implicitWidth: uTxt.implicitWidth + 8
                        color: uMouse.containsMouse ? Theme.alpha(Theme.yellow, 0.19) : Theme.alpha(Theme.yellow, 0.09)
                        Text {
                            id: uTxt
                            anchors.centerIn: parent
                            text: "Undo"
                            color: Theme.yellow
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                        MouseArea {
                            id: uMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                diffDrawer.selectedIndex = index;
                                diffDrawer.revertActive();
                                diffKeyHost.forceActiveFocus();
                            }
                        }
                    }
                }
            }
        }

        AgentDiffViewer {
            visible: diffDrawer.viewerOpen && !!(diffDrawer.activeDiff && diffDrawer.activeDiff.unifiedDiff && String(diffDrawer.activeDiff.unifiedDiff).length > 0)
            Layout.fillWidth: true
            unifiedDiff: diffDrawer.activeDiff ? String(diffDrawer.activeDiff.unifiedDiff || "") : ""
            maxHeight: 146
        }
    }
}
