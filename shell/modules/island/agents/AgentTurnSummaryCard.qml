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
    property bool diffsExpanded: false

    signal rewindRequested(int turnIndex)
    signal artifactRequested(var artifact)
    signal revertDiffRequested(string filePath)
    signal copyRequested(string text)

    readonly property var diffsList: {
        const td = summary.turnData ? AgentService.asList(summary.turnData.diffs) : [];
        return td.length > 0 ? td : AgentService.asList(summary.fallbackDiffs);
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

    readonly property var artifactsList: summary.turnData ? AgentService.asList(summary.turnData.artifacts) : []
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

    // Collapsed 1-line changed-files summary bar; expands lazily when clicked
    Rectangle {
        visible: summary.diffsList.length > 0
        Layout.fillWidth: true
        height: 24
        radius: 6
        color: diffHdrMouse.containsMouse
            ? Theme.alpha(Theme.surfaceCodeHeader, 0.24)
            : Theme.alpha(Theme.surfaceCodeHeader, 0.13)

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            spacing: 7

            Text {
                text: "󰈔"
                color: Theme.link
                font.family: Theme.fontIcon
                font.pixelSize: 11
            }

            Text {
                text: summary.diffsList.length === 1
                    ? "1 file changed"
                    : (summary.diffsList.length + " files changed")
                color: Theme.textBody
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.Medium
            }

            Text {
                visible: summary.totalAdded > 0
                text: "+" + summary.totalAdded
                color: Theme.greenSoft
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Text {
                visible: summary.totalRemoved > 0
                text: "-" + summary.totalRemoved
                color: Theme.redSoft
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Item { Layout.fillWidth: true }

            Text {
                text: summary.diffsExpanded ? "▾" : "▸"
                color: diffHdrMouse.containsMouse ? Theme.textPrimary : Theme.textFaint
                font.family: Theme.fontUI
                font.pixelSize: 10
            }
        }

        MouseArea {
            id: diffHdrMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: summary.diffsExpanded = !summary.diffsExpanded
        }
    }

    Loader {
        active: summary.diffsExpanded && summary.diffsList.length > 0
        visible: active
        Layout.fillWidth: true
        Layout.preferredHeight: item ? item.implicitHeight : 0
        sourceComponent: diffListComp
    }

    Component {
        id: diffListComp
        ColumnLayout {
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
                        color: Theme.alpha(Theme.surfaceCodeHeader, 0.13)

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 6
                            spacing: 7

                            Text {
                                text: "󰈔"
                                color: diffRow.isReverted ? Theme.textFaint : Theme.link
                                font.family: Theme.fontIcon
                                font.pixelSize: 11
                            }

                            Text {
                                Layout.fillWidth: true
                                text: diffRow.rel || U.basename(diffRow.filePath)
                                color: diffRow.isReverted ? Theme.textFaint : Theme.textBody
                                font.family: Theme.fontIcon
                                font.pixelSize: 10
                                font.strikeout: diffRow.isReverted
                                elide: Text.ElideLeft
                            }

                            Text {
                                visible: diffRow.added > 0
                                text: "+" + diffRow.added
                                color: Theme.greenSoft
                                font.family: Theme.fontIcon
                                font.pixelSize: 10
                            }

                            Text {
                                visible: diffRow.removed > 0
                                text: "-" + diffRow.removed
                                color: Theme.redSoft
                                font.family: Theme.fontIcon
                                font.pixelSize: 10
                            }

                            Rectangle {
                                visible: diffRow.udiff.length > 0
                                height: 17
                                radius: 4
                                implicitWidth: dTxt.implicitWidth + 10
                                color: diffRow.isOpen ? Theme.accentTint : (dMouse.containsMouse ? Theme.surfaceCard : "transparent")
                                Text {
                                    id: dTxt
                                    anchors.centerIn: parent
                                    text: diffRow.isOpen ? "Hide" : "Diff"
                                    color: diffRow.isOpen ? Theme.link : Theme.textSubtle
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
                                color: Theme.successTint
                                Text {
                                    id: revDoneTxt
                                    anchors.centerIn: parent
                                    text: "Reverted"
                                    color: Theme.greenSoft
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                }
                            }

                            Rectangle {
                                visible: !diffRow.isReverted && summary.conversationId.length > 0
                                height: 17
                                radius: 4
                                implicitWidth: undoTxt.implicitWidth + 10
                                color: undoMouse.containsMouse ? Theme.alpha(Theme.yellow, 0.17) : Theme.alpha(Theme.yellow, 0.09)
                                Text {
                                    id: undoTxt
                                    anchors.centerIn: parent
                                    text: "Undo"
                                    color: Theme.textWarmNote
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

                    Loader {
                        active: diffRow.isOpen && diffRow.udiff.length > 0
                        visible: active
                        Layout.fillWidth: true
                        Layout.preferredHeight: item ? item.implicitHeight : 0
                        sourceComponent: Component {
                            AgentDiffViewer {
                                unifiedDiff: diffRow.udiff
                                maxHeight: 200
                            }
                        }
                    }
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
                color: artMouse.containsMouse ? Theme.accentTintHover : Theme.accentTint

                Text {
                    id: artTxt
                    anchors.centerIn: parent
                    text: "󰈙 " + String((modelData && (modelData.fileName || U.basename(modelData.path))) || "artifact")
                    color: Theme.link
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
            color: Theme.textMetaDim
            font.family: Theme.fontUI
            font.pixelSize: 10
            elide: Text.ElideRight
            Layout.maximumWidth: 180
        }

        Text {
            visible: !summary.hasProcessAbove && summary.elapsedLabel.length > 0
            text: summary.elapsedLabel
            color: Theme.textFeedMuted
            font.family: Theme.fontIcon
            font.pixelSize: 10
        }

        Item { Layout.fillWidth: true }

        // Rewind to this turn
        Rectangle {
            visible: summary.conversationId.length > 0
            height: 20
            width: 22
            radius: 5
            color: rewindMouse.containsMouse ? Theme.alpha(Theme.textWhite, 0.07) : "transparent"

            Text {
                anchors.centerIn: parent
                text: "↺"
                color: rewindMouse.containsMouse ? Theme.textWarmNote : Theme.textFaint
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
            color: copyMouse.containsMouse ? Theme.alpha(Theme.textWhite, 0.07) : "transparent"

            Text {
                id: copyBtnTxt
                anchors.centerIn: parent
                text: "Copy"
                color: copyMouse.containsMouse ? Theme.textBody : Theme.textFaint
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
