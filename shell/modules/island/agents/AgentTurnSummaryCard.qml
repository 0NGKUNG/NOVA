import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Slim post-output footer below assistant reply:
//   - Changed files list with inline borderless Diff viewer & Undo (revert)
//   - Generated artifacts pills
//   - Minimal quiet action strip (model, optional elapsed, files count, Rewind, Copy)
// Completed thinking/process timeline now lives cleanly ABOVE the output in AgentLiveProcessCard.
ColumnLayout {
    id: summary

    property var turnData: null
    property var fallbackDiffs: []
    property string fallbackModelName: ""
    property string assistantOutput: ""
    property int turnIndex: 0
    property bool hasProcessAbove: false
    property string workspacePath: ""
    property string conversationId: ""

    property var expandedDiffs: ({})

    signal rewindRequested(int turnIndex)
    signal artifactRequested(var artifact)
    signal revertDiffRequested(string filePath)
    signal copyRequested(string text)

    readonly property var diffsList: {
        const td = summary.turnData ? NovaDaemon.asList(summary.turnData.diffs) : [];
        return td.length > 0 ? td : NovaDaemon.asList(summary.fallbackDiffs);
    }

    readonly property int totalAdded: {
        let a = 0;
        for (let i = 0; i < summary.diffsList.length; i++) a += Number((summary.diffsList[i] && summary.diffsList[i].addedLines) || 0);
        return a;
    }
    readonly property int totalRemoved: {
        let r = 0;
        for (let i = 0; i < summary.diffsList.length; i++) r += Number((summary.diffsList[i] && summary.diffsList[i].removedLines) || 0);
        return r;
    }

    readonly property var artifactsList: summary.turnData ? NovaDaemon.asList(summary.turnData.artifacts) : []
    readonly property string elapsedLabel: summary.turnData
        ? U.formatElapsed(summary.turnData.startedAt, summary.turnData.completedAt, 0)
        : ""
    readonly property string modelLabel: {
        if (summary.turnData && summary.turnData.modelName) return String(summary.turnData.modelName);
        return String(summary.fallbackModelName || "");
    }
    readonly property bool hasFooterContent: summary.assistantOutput.length > 0
        || summary.diffsList.length > 0
        || summary.artifactsList.length > 0

    function toggleDiff(path) {
        const next = Object.assign({}, summary.expandedDiffs);
        next[path] = !next[path];
        summary.expandedDiffs = next;
    }

    spacing: 6

    // Automatic Changed Files list (borderless) with Diff toggle & Undo revert
    ColumnLayout {
        visible: summary.diffsList.length > 0
        Layout.fillWidth: true
        spacing: 3

        Repeater {
            model: summary.diffsList
            delegate: ColumnLayout {
                id: diffRow
                required property var modelData
                readonly property string filePath: String((modelData && modelData.filePath) || "")
                readonly property string rel: U.relPath(diffRow.filePath, summary.workspacePath)
                readonly property int added: Number((modelData && modelData.addedLines) || 0)
                readonly property int removed: Number((modelData && modelData.removedLines) || 0)
                readonly property bool isReverted: !!(modelData && modelData.reverted)
                readonly property string udiff: String((modelData && modelData.unifiedDiff) || "")
                readonly property bool isOpen: !!summary.expandedDiffs[diffRow.filePath]

                Layout.fillWidth: true
                spacing: 3

                Rectangle {
                    Layout.fillWidth: true
                    height: 24
                    radius: 6
                    color: "#22141422"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 6
                        spacing: 7

                        Text {
                            text: "󰈔"
                            color: diffRow.isReverted ? U.C.textFaint : U.C.link
                            font.family: Theme.fontIcon
                            font.pixelSize: 11
                        }

                        Text {
                            Layout.fillWidth: true
                            text: diffRow.rel || U.basename(diffRow.filePath)
                            color: diffRow.isReverted ? U.C.textFaint : U.C.textBody
                            font.family: Theme.fontIcon
                            font.pixelSize: 10
                            font.strikeout: diffRow.isReverted
                            elide: Text.ElideLeft
                        }

                        Text {
                            visible: diffRow.added > 0
                            text: "+" + diffRow.added
                            color: "#8fd492"
                            font.family: Theme.fontIcon
                            font.pixelSize: 10
                        }

                        Text {
                            visible: diffRow.removed > 0
                            text: "-" + diffRow.removed
                            color: "#e68ba4"
                            font.family: Theme.fontIcon
                            font.pixelSize: 10
                        }

                        Rectangle {
                            visible: diffRow.udiff.length > 0
                            height: 17
                            radius: 4
                            implicitWidth: dTxt.implicitWidth + 10
                            color: diffRow.isOpen ? "#2689b4fa" : (dMouse.containsMouse ? "#14ffffff" : "transparent")
                            Text {
                                id: dTxt
                                anchors.centerIn: parent
                                text: diffRow.isOpen ? "Hide" : "Diff"
                                color: diffRow.isOpen ? U.C.link : U.C.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: Font.Medium
                            }
                            MouseArea {
                                id: dMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: summary.toggleDiff(diffRow.filePath)
                            }
                        }

                        Rectangle {
                            visible: diffRow.isReverted
                            height: 17
                            radius: 4
                            implicitWidth: revDoneTxt.implicitWidth + 10
                            color: "#1ea6e3a1"
                            Text {
                                id: revDoneTxt
                                anchors.centerIn: parent
                                text: "Reverted"
                                color: "#8fd492"
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                            }
                        }

                        Rectangle {
                            visible: !diffRow.isReverted && summary.conversationId.length > 0
                            height: 17
                            radius: 4
                            implicitWidth: undoTxt.implicitWidth + 10
                            color: undoMouse.containsMouse ? "#2cf9e2af" : "#16f9e2af"
                            Text {
                                id: undoTxt
                                anchors.centerIn: parent
                                text: "Undo"
                                color: "#e6cd93"
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: Font.Medium
                            }
                            MouseArea {
                                id: undoMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: summary.revertDiffRequested(diffRow.filePath)
                            }
                        }
                    }
                }

                AgentDiffViewer {
                    visible: diffRow.isOpen && diffRow.udiff.length > 0
                    Layout.fillWidth: true
                    unifiedDiff: diffRow.udiff
                    maxHeight: 200
                }
            }
        }
    }

    // Artifacts pills (borderless)
    Flow {
        visible: summary.artifactsList.length > 0
        Layout.fillWidth: true
        spacing: 5

        Repeater {
            model: summary.artifactsList
            delegate: Rectangle {
                required property var modelData
                height: 20
                radius: 5
                implicitWidth: artTxt.implicitWidth + 12
                color: artMouse.containsMouse ? "#2a89b4fa" : "#1889b4fa"

                Text {
                    id: artTxt
                    anchors.centerIn: parent
                    text: "󰈙 " + String((modelData && (modelData.fileName || U.basename(modelData.path))) || "artifact")
                    color: U.C.link
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                }

                MouseArea {
                    id: artMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: summary.artifactRequested(modelData)
                }
            }
        }
    }

    // Minimal quiet action strip
    RowLayout {
        visible: summary.hasFooterContent
        Layout.fillWidth: true
        spacing: 8

        Text {
            visible: summary.modelLabel.length > 0
            text: summary.modelLabel
            color: "#6e7694"
            font.family: Theme.fontUI
            font.pixelSize: 10
            elide: Text.ElideRight
            Layout.maximumWidth: 180
        }

        Text {
            visible: !summary.hasProcessAbove && summary.elapsedLabel.length > 0
            text: summary.elapsedLabel
            color: U.C.textMuted
            font.family: Theme.fontIcon
            font.pixelSize: 10
        }

        Row {
            visible: summary.diffsList.length > 0
            spacing: 4
            Text {
                text: summary.diffsList.length + (summary.diffsList.length === 1 ? " file" : " files")
                color: U.C.textSubtle
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }
            Text {
                visible: summary.totalAdded > 0
                text: "+" + summary.totalAdded
                color: "#8fd492"
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }
            Text {
                visible: summary.totalRemoved > 0
                text: "-" + summary.totalRemoved
                color: "#e68ba4"
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }
        }

        Item { Layout.fillWidth: true }

        // Rewind to this turn
        Rectangle {
            visible: summary.conversationId.length > 0
            height: 20
            width: 22
            radius: 5
            color: rewindMouse.containsMouse ? "#12ffffff" : "transparent"

            Text {
                anchors.centerIn: parent
                text: "↺"
                color: rewindMouse.containsMouse ? "#e6cd93" : U.C.textFaint
                font.family: Theme.fontUI
                font.pixelSize: 12
            }

            MouseArea {
                id: rewindMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: summary.rewindRequested(summary.turnIndex)
            }
        }

        // Copy reply
        Rectangle {
            visible: summary.assistantOutput.length > 0
            height: 20
            radius: 5
            implicitWidth: copyBtnTxt.implicitWidth + 10
            color: copyMouse.containsMouse ? "#12ffffff" : "transparent"

            Text {
                id: copyBtnTxt
                anchors.centerIn: parent
                text: "Copy"
                color: copyMouse.containsMouse ? U.C.textBody : U.C.textFaint
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            MouseArea {
                id: copyMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: summary.copyRequested(summary.assistantOutput)
            }
        }
    }
}
