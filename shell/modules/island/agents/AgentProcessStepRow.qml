import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Renders one expandable tool step row inside AgentLiveProcessCard.
ColumnLayout {
    id: stepItem

    required property var stepData
    required property string stepKey
    property bool isCardLive: false
    property string workspacePath: ""
    property double nowMs: Date.now()
    property bool isOpen: false

    signal toggleRequested(string key)

    readonly property string stStatus: String((stepItem.stepData && stepItem.stepData.status) || (stepItem.isCardLive ? "running" : "done")).toLowerCase()
    readonly property bool isStepRunning: stepItem.isCardLive && (stepItem.stStatus === "running" || stepItem.stStatus === "waiting")
    readonly property string cmdLine: (stepItem.stepData && stepItem.stepData.commandLine) ? String(stepItem.stepData.commandLine).trim() : ""
    readonly property string rawDetail: (stepItem.stepData && stepItem.stepData.detail) ? String(stepItem.stepData.detail).trim() : ""
    readonly property string rawDiff: (stepItem.stepData && stepItem.stepData.unifiedDiff) ? String(stepItem.stepData.unifiedDiff) : ""
    readonly property bool hasDetail: stepItem.cmdLine.length > 0 || stepItem.rawDetail.length > 0 || stepItem.rawDiff.length > 0
    readonly property string verb: String((stepItem.stepData && (stepItem.stepData.verb || stepItem.stepData.toolName)) || "Tool")
    readonly property string toolLbl: U.toolDisplayName(stepItem.stepData ? stepItem.stepData.toolName : "", stepItem.verb)
    readonly property string fullPath: (stepItem.stepData && stepItem.stepData.filePath) ? String(stepItem.stepData.filePath) : ""
    readonly property string shortPath: U.shortDisplayPath(stepItem.fullPath, stepItem.workspacePath)
    readonly property string lineSuffix: (stepItem.stepData && stepItem.stepData.lineRange) ? (":" + String(stepItem.stepData.lineRange).replace(/^#?L/i, "")) : ""
    readonly property string argPreview: {
        if (stepItem.cmdLine.length > 0) return stepItem.cmdLine.replace(/\s+/g, " ");
        if (stepItem.shortPath.length > 0) return stepItem.shortPath + stepItem.lineSuffix;
        return String((stepItem.stepData && (stepItem.stepData.summary || stepItem.stepData.toolName)) || "");
    }
    readonly property int added: Number((stepItem.stepData && stepItem.stepData.addedLines) || 0)
    readonly property int removed: Number((stepItem.stepData && stepItem.stepData.removedLines) || 0)
    readonly property bool hasExitCode: !!(stepItem.stepData && stepItem.stepData.exitCode !== undefined && stepItem.stepData.exitCode !== null)
    readonly property int exitCodeVal: stepItem.hasExitCode ? Number(stepItem.stepData.exitCode) : 0
    readonly property string stepDurLabel: {
        if (!stepItem.stepData) return "";
        const s0 = stepItem.stepData.startedAt ? String(stepItem.stepData.startedAt) : "";
        const s1 = stepItem.stepData.completedAt ? String(stepItem.stepData.completedAt) : "";
        if (!s0) return "";
        return U.formatElapsed(s0, s1, stepItem.isStepRunning ? stepItem.nowMs : 0);
    }

    function escapeStyled(s) {
        return String(s || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    function statusColor(st) {
        if (st === "done") return Theme.greenSoft;
        if (st === "error" || st === "failed") return Theme.redSoft;
        if (st === "waiting") return Theme.yellowSoft;
        return Theme.link;
    }

    spacing: 2

    Rectangle {
        Layout.fillWidth: true
        height: 21
        radius: 4
        color: (stepMouse.containsMouse && stepItem.hasDetail) ? Theme.alpha(Theme.textWhite, 0.06) : "transparent"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 2
            anchors.rightMargin: 2
            spacing: 5

            Text {
                text: stepItem.stStatus === "error" || stepItem.stStatus === "failed"
                    ? "✗"
                    : (stepItem.stStatus === "waiting" ? "◐" : "●")
                color: stepItem.statusColor(stepItem.stStatus)
                font.family: Theme.fontIcon
                font.pixelSize: 9

                SequentialAnimation on opacity {
                    running: stepItem.visible && stepItem.isStepRunning
                    loops: Animation.Infinite
                    onRunningChanged: if (!running && parent) parent.opacity = 1.0
                    NumberAnimation { from: 1.0; to: 0.25; duration: 600; easing.type: Easing.InOutSine }
                    NumberAnimation { from: 0.25; to: 1.0; duration: 600; easing.type: Easing.InOutSine }
                }
            }

            Text {
                Layout.fillWidth: true
                textFormat: Text.StyledText
                text: "<font color=\"" + String(Theme.verbColor(stepItem.verb)) + "\"><b>"
                    + stepItem.escapeStyled(stepItem.toolLbl)
                    + "</b></font><font color=\"" + String(Theme.textFaint) + "\">(</font><font color=\"" + String(Theme.textBody) + "\">"
                    + stepItem.escapeStyled(stepItem.argPreview)
                    + "</font><font color=\"" + String(Theme.textFaint) + "\">)</font>"
                font.family: Theme.fontIcon
                font.pixelSize: 10
                elide: Text.ElideRight
            }

            Text {
                visible: stepItem.hasExitCode && stepItem.exitCodeVal !== 0
                text: "exit " + stepItem.exitCodeVal
                color: Theme.redSoft
                font.family: Theme.fontIcon
                font.pixelSize: 9
            }

            Text {
                visible: stepItem.added > 0 || stepItem.removed > 0
                text: (stepItem.added > 0 ? ("+" + stepItem.added) : "") + (stepItem.added > 0 && stepItem.removed > 0 ? " " : "") + (stepItem.removed > 0 ? ("-" + stepItem.removed) : "")
                color: stepItem.removed > stepItem.added ? Theme.redSoft : Theme.greenSoft
                font.family: Theme.fontIcon
                font.pixelSize: 9
            }

            Text {
                visible: stepItem.stepDurLabel.length > 0
                text: stepItem.stepDurLabel
                color: stepItem.isStepRunning ? Theme.textMetaBlue : Theme.textMetaDim
                font.family: Theme.fontIcon
                font.pixelSize: 9
            }

            Text {
                visible: stepItem.hasDetail
                text: stepItem.isOpen ? "▾" : "▸"
                color: stepMouse.containsMouse ? Theme.textBody : Theme.textFaint
                font.family: Theme.fontUI
                font.pixelSize: 9
            }
        }

        MouseArea {
            id: stepMouse
            anchors.fill: parent
            hoverEnabled: stepItem.hasDetail
            enabled: stepItem.hasDetail
            cursorShape: stepItem.hasDetail ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: stepItem.toggleRequested(stepItem.stepKey)
        }
    }

    Text {
        visible: stepItem.isStepRunning
        Layout.leftMargin: 15
        text: U.runningActivityLabel(stepItem.stepData ? stepItem.stepData.toolName : "", stepItem.verb)
        color: Theme.link
        font.family: Theme.fontUI
        font.pixelSize: 10
    }

    // Expanded step detail (lazy-loaded so collapsed rows never instantiate TextEdit/Flickable/ListView)
    Loader {
        id: stepDetailLoader
        active: stepItem.isOpen && stepItem.hasDetail
        visible: active
        Layout.fillWidth: true
        Layout.leftMargin: 14
        Layout.preferredHeight: item ? item.implicitHeight : 0
        sourceComponent: stepDetailComp
    }

    Component {
        id: stepDetailComp
        ColumnLayout {
            spacing: 4

        // Full command block with Copy button
        Rectangle {
            visible: stepItem.cmdLine.length > 0
            Layout.fillWidth: true
            radius: 5
            color: Theme.surfaceStepCmd
            implicitHeight: cmdRow.implicitHeight + 10

            RowLayout {
                id: cmdRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 6

                TextEdit {
                    Layout.fillWidth: true
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.WrapAnywhere
                    textFormat: TextEdit.PlainText
                    text: stepItem.cmdLine
                    color: Theme.verbRun
                    selectionColor: Theme.selectionBg
                    selectedTextColor: Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                }

                Rectangle {
                    Layout.alignment: Qt.AlignTop
                    height: 16
                    radius: 4
                    implicitWidth: cmdCopyTxt.implicitWidth + 8
                    color: cmdCopyMouse.containsMouse ? Theme.glassPillHover : "transparent"

                    Text {
                        id: cmdCopyTxt
                        anchors.centerIn: parent
                        text: "Copy"
                        color: cmdCopyMouse.containsMouse ? Theme.textPrimary : Theme.textFaint
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }

                    MouseArea {
                        id: cmdCopyMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ClipboardService.copyText(stepItem.cmdLine)
                    }
                }
            }
        }

        // Scrollable output block
        Rectangle {
            visible: stepItem.rawDetail.length > 0
            Layout.fillWidth: true
            radius: 5
            color: Theme.surfaceStepOut
            implicitHeight: Math.min(160, Math.max(22, detailTxt.contentHeight + 12))
            clip: true

            Flickable {
                anchors.fill: parent
                anchors.margins: 6
                contentWidth: width
                contentHeight: detailTxt.contentHeight
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                TextEdit {
                    id: detailTxt
                    width: parent.width
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.WrapAnywhere
                    textFormat: TextEdit.PlainText
                    text: stepItem.rawDetail
                    color: Theme.textSubtle
                    selectionColor: Theme.selectionBg
                    selectedTextColor: Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                }
            }
        }

            Loader {
                active: stepItem.rawDiff.length > 0
                visible: active
                Layout.fillWidth: true
                Layout.preferredHeight: item ? item.implicitHeight : 0
                sourceComponent: Component {
                    AgentDiffViewer {
                        unifiedDiff: stepItem.rawDiff
                        maxHeight: 160
                    }
                }
            }
        }
    }
}
