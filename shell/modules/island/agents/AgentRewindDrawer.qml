import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Flush inline /rewind (/undo) drawer: previews dropped turns + files to revert/delete,
// toggles "Revert code changes", and calls /api/session/rewind to undo conversation AND code.
Item {
    id: rewindDrawer

    required property var controller
    property var session: null
    property int initialTurnIndex: -1
    property int selectedIndex: 0
    property var preview: null
    property bool previewLoading: false
    property bool executing: false
    property bool revertCode: true
    property bool _alive: true

    Component.onDestruction: rewindDrawer._alive = false

    readonly property var turns: rewindDrawer.session ? AgentService.asList(rewindDrawer.session.turns) : []
    readonly property string conversationId: rewindDrawer.session ? String(rewindDrawer.session.conversationId || "") : ""
    readonly property var revertFiles: rewindDrawer.preview ? AgentService.asList(rewindDrawer.preview.filesToRevert) : []
    readonly property var deleteFiles: rewindDrawer.preview ? AgentService.asList(rewindDrawer.preview.filesToDelete) : []
    readonly property bool canRevertCode: !!(rewindDrawer.preview && rewindDrawer.preview.canRevertCode)

    implicitHeight: rewindDrawer.turns.length === 0 ? 84 : 292

    function focusModal() {
        rewindKeyHost.forceActiveFocus();
    }

    property int _previewSeq: 0

    function loadPreview(idx) {
        if (!rewindDrawer.conversationId || idx < 0 || idx >= rewindDrawer.turns.length) {
            rewindDrawer._previewSeq += 1;
            rewindDrawer.previewLoading = false;
            rewindDrawer.preview = null;
            return;
        }
        const seq = ++rewindDrawer._previewSeq;
        rewindDrawer.previewLoading = true;
        AgentService.previewSessionRewind(rewindDrawer.conversationId, idx, res => {
            if (!rewindDrawer || !rewindDrawer._alive || seq !== rewindDrawer._previewSeq) return;
            rewindDrawer.previewLoading = false;
            if (res && res.ok && res.preview) {
                rewindDrawer.preview = res.preview;
                rewindDrawer.revertCode = !!res.preview.canRevertCode;
            } else {
                rewindDrawer.preview = null;
            }
        });
    }

    function executeRewind() {
        if (rewindDrawer.executing || rewindDrawer.previewLoading || !rewindDrawer.conversationId || rewindDrawer.turns.length === 0) return;
        const idx = Math.max(0, Math.min(rewindDrawer.turns.length - 1, rewindDrawer.selectedIndex));
        const doCode = rewindDrawer.canRevertCode && rewindDrawer.revertCode;
        rewindDrawer.executing = true;
        AgentService.rewindSession(rewindDrawer.conversationId, idx, doCode, res => {
            if (!rewindDrawer || !rewindDrawer._alive) return;
            rewindDrawer.executing = false;
            if (res && res.ok && res.result) {
                const r = res.result;
                if (r.restoredPrompt && String(r.restoredPrompt).length > 0) {
                    rewindDrawer.controller.setComposerText(String(r.restoredPrompt));
                }
                const revCount = AgentService.asList(r.revertedFiles).length + AgentService.asList(r.deletedFiles).length;
                rewindDrawer.controller.showCliToast(revCount > 0 ? ("Rewound + reverted " + revCount + " files") : "Rewound conversation");
                rewindDrawer.controller.closePopover();
            } else {
                rewindDrawer.controller.showCliToast((res && res.error) ? String(res.error) : "Rewind failed");
            }
        });
    }

    Component.onCompleted: {
        if (rewindDrawer.turns.length > 0) {
            const init = (rewindDrawer.initialTurnIndex >= 0 && rewindDrawer.initialTurnIndex < rewindDrawer.turns.length)
                ? rewindDrawer.initialTurnIndex
                : rewindDrawer.turns.length - 1;
            rewindDrawer.selectedIndex = init;
            rewindDrawer.loadPreview(init);
        }
    }

    onSelectedIndexChanged: rewindDrawer.loadPreview(rewindDrawer.selectedIndex)

    FocusScope {
        id: rewindKeyHost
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
                const n = rewindDrawer.turns.length;
                if (n > 0) {
                    rewindDrawer.selectedIndex = Math.max(0, Math.min(n - 1, rewindDrawer.selectedIndex + (event.key === Qt.Key_Down ? 1 : -1)));
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Space || event.key === Qt.Key_Tab) {
                if (rewindDrawer.canRevertCode) rewindDrawer.revertCode = !rewindDrawer.revertCode;
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                rewindDrawer.executeRewind();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Escape) {
                rewindDrawer.controller.closePopover();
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
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                text: "Rewind & Undo"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.DemiBold
            }

            Item { Layout.fillWidth: true }

            Text {
                text: "↑↓ turn · Space code toggle · ↵ rewind · Esc"
                color: Theme.textDim
                font.family: Theme.fontIcon
                font.pixelSize: 9
            }
        }

        Text {
            visible: rewindDrawer.turns.length === 0
            Layout.fillWidth: true
            Layout.topMargin: 12
            horizontalAlignment: Text.AlignHCenter
            text: "No turns available to rewind in this session"
            color: Theme.textDim
            font.family: Theme.fontUI
            font.pixelSize: 11
        }

        RowLayout {
            visible: rewindDrawer.turns.length > 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            // Left: Turn list
            ListView {
                Layout.preferredWidth: 380
                Layout.fillHeight: true
                clip: true
                spacing: 2
                boundsBehavior: Flickable.StopAtBounds
                model: rewindDrawer.turns

                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    readonly property bool kbSelected: index === rewindDrawer.selectedIndex
                    readonly property int diffCount: modelData ? AgentService.asList(modelData.diffs).length : 0

                    width: parent ? parent.width : 0
                    height: 36
                    radius: 7
                    color: kbSelected ? Theme.islandPill : (tMouse.containsMouse ? Theme.glassPillHover : "transparent")

                    MouseArea {
                        id: tMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            rewindDrawer.selectedIndex = index;
                            rewindKeyHost.forceActiveFocus();
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 8
                        spacing: 7

                        Text {
                            text: "T" + (index + 1)
                            color: parent.parent.kbSelected ? Theme.yellow : Theme.textDim
                            font.family: Theme.fontIcon
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }

                        Text {
                            Layout.fillWidth: true
                            text: String((modelData && modelData.userPrompt) || "(empty turn)").replace(/\s+/g, " ")
                            color: parent.parent.kbSelected ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: parent.parent.diffCount > 0
                            text: parent.parent.diffCount + "f"
                            color: Theme.accent
                            font.family: Theme.fontIcon
                            font.pixelSize: 9
                        }
                    }
                }
            }

            // Right: Live Preview + Revert Code toggle
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 8
                color: Theme.surfaceInset
                border.width: 1
                border.color: Theme.alpha(Theme.textSecondary, 0.10)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    Text {
                        text: rewindDrawer.previewLoading
                            ? "Checking snapshot..."
                            : (rewindDrawer.preview
                                ? ("Drops " + rewindDrawer.preview.droppedTurnsCount + (rewindDrawer.preview.droppedTurnsCount === 1 ? " turn" : " turns") + " · restores prompt")
                                : "Select a turn to preview")
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }

                    Text {
                        visible: !!rewindDrawer.preview
                        text: {
                            const m = rewindDrawer.preview ? String(rewindDrawer.preview.codeRevertMethod || "none") : "none";
                            if (m === "git_checkpoint") return "Method: shadow git checkpoint (index untouched)";
                            if (m === "diff_replay") return "Method: reverse diff replay";
                            return "Method: conversation only (no code snapshot)";
                        }
                        color: Theme.textMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: 9
                    }

                    Flickable {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentHeight: prevCol.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: prevCol
                            width: parent ? parent.width : 0
                            spacing: 2

                            Repeater {
                                model: rewindDrawer.revertFiles
                                delegate: Text {
                                    required property var modelData
                                    text: "↺ " + String(modelData || "")
                                    color: Theme.yellow
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 9
                                    elide: Text.ElideLeft
                                    Layout.fillWidth: true
                                }
                            }

                            Repeater {
                                model: rewindDrawer.deleteFiles
                                delegate: Text {
                                    required property var modelData
                                    text: "− " + String(modelData || "") + " (delete new file)"
                                    color: Theme.red
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 9
                                    elide: Text.ElideLeft
                                    Layout.fillWidth: true
                                }
                            }

                            Text {
                                visible: !!(rewindDrawer.preview && rewindDrawer.preview.warning)
                                Layout.fillWidth: true
                                text: String((rewindDrawer.preview && rewindDrawer.preview.warning) || "")
                                color: Theme.yellow
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            height: 24
                            radius: 6
                            implicitWidth: chkRow.implicitWidth + 14
                            opacity: rewindDrawer.canRevertCode ? 1.0 : 0.45
                            color: (rewindDrawer.canRevertCode && rewindDrawer.revertCode) ? Theme.successTint : Theme.alpha(Theme.textSecondary, 0.14)

                            Row {
                                id: chkRow
                                anchors.centerIn: parent
                                spacing: 6
                                Text {
                                    text: (rewindDrawer.canRevertCode && rewindDrawer.revertCode) ? "☑" : "☐"
                                    color: (rewindDrawer.canRevertCode && rewindDrawer.revertCode) ? Theme.green : Theme.textMuted
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 11
                                }
                                Text {
                                    text: "Revert code changes"
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                enabled: rewindDrawer.canRevertCode
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    rewindDrawer.revertCode = !rewindDrawer.revertCode;
                                    rewindKeyHost.forceActiveFocus();
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            height: 24
                            radius: 6
                            implicitWidth: goTxt.implicitWidth + 18
                            color: rewindDrawer.executing ? Theme.alpha(Theme.yellow, 0.25) : (goMouse.containsMouse ? Theme.pink : Theme.yellow)
                            Text {
                                id: goTxt
                                anchors.centerIn: parent
                                text: rewindDrawer.executing ? "Rewinding..." : "Rewind"
                                color: Theme.textOnAccent
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Bold
                            }
                            MouseArea {
                                id: goMouse
                                anchors.fill: parent
                                enabled: !rewindDrawer.executing
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: rewindDrawer.executeRewind()
                            }
                        }
                    }
                }
            }
        }
    }
}
