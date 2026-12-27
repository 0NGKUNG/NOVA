import QtQuick
import QtQuick.Layouts
import Quickshell.Hyprland
import "../../../config"
import "../../../services"

// Passive live CLI/App Approval Card with scrollable command/diff preview
// so long payloads never push action buttons off-screen.
Item {
    id: card

    property bool shown: false

    readonly property var req: MissionControlService.urgentApproval
    readonly property int queueCount: MissionControlService.pendingApprovals ? MissionControlService.pendingApprovals.length : 0
    readonly property string riskLvl: (req && req.risk && req.risk.level) ? String(req.risk.level).toLowerCase() : "medium"
    readonly property int riskScore: (req && req.risk && typeof req.risk.score === "number") ? req.risk.score : 0
    readonly property color riskCol: (riskLvl === "critical" || riskLvl === "high")
        ? Theme.red
        : (riskLvl === "medium" ? Theme.yellow : Theme.accent)
    readonly property string gotoLabel: {
        const _e = Hyprland.toplevels.values.length;
        return "Go to " + (SearchService.approvalSourceLabel(req) || "CLI");
    }
    readonly property bool isBypassSandbox: {
        if (!req) return false;
        if (req.risk && Array.isArray(req.risk.tags) && req.risk.tags.indexOf("sandbox-bypass") !== -1) return true;
        const args = req.toolArgs;
        if (!args || typeof args !== "object") return false;
        const keys = ["BypassSandbox", "bypassSandbox", "bypass_sandbox"];
        for (let i = 0; i < keys.length; i++) {
            const v = args[keys[i]];
            if (v === true || String(v).trim().toLowerCase() === "true") return true;
        }
        return false;
    }
    readonly property string toolSummary: {
        if (!req || !req.toolArgs || !req.toolArgs.toolSummary) return "";
        return String(req.toolArgs.toolSummary).trim().replace(/^"(.*)"$/, "$1");
    }
    readonly property string riskReasonsText: {
        if (!req || !req.risk || !Array.isArray(req.risk.reasons) || req.risk.reasons.length === 0) return "";
        return req.risk.reasons.join(" · ");
    }
    readonly property var diffPrev: (req && req.diffPreview) ? req.diffPreview : null
    readonly property string bodyPreview: req
        ? String(req.commandLine || req.targetFile || "Requires approval")
        : ""
    readonly property string diffSnippet: {
        if (!diffPrev || !diffPrev.unifiedDiff) return "";
        const lines = String(diffPrev.unifiedDiff).split("\n");
        const out = [];
        for (let i = 0; i < lines.length && out.length < 16; i++) {
            const ln = lines[i];
            if (ln.indexOf("---") === 0 || ln.indexOf("+++") === 0) continue;
            out.push(ln);
        }
        return out.join("\n");
    }
    readonly property real cardHeight: Math.max(142, Math.min(280, Math.round(approvalLayout.implicitHeight + 24)))

    function triggerOption(idx) {
        if (!card.req) return;
        if (idx === 0) SearchService.approveRequest(card.req);
        else if (idx === 1) SearchService.denyRequest(card.req);
        else if (idx === 2) SearchService.goToApprovalSource(card.req);
    }

    height: approvalLayout.implicitHeight + 24
    opacity: card.shown ? 1.0 : 0.0
    visible: opacity > 0.01
    enabled: card.shown
    Behavior on opacity { NumberAnimation { duration: 140 } }

    ColumnLayout {
        id: approvalLayout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: 12
        spacing: 8

        // Row 1: Header
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            spacing: Theme.spaceSm

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 8
                height: 8
                radius: 4
                color: card.riskCol

                SequentialAnimation on opacity {
                    running: card.shown
                    loops: Animation.Infinite
                    alwaysRunToEnd: false
                    NumberAnimation { to: 0.35; duration: 650; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
                }
            }

            Text {
                text: card.req ? ((card.req.toolName || "Tool") + " · " + (card.req.workspaceName || "CLI")) : ""
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 13
                font.weight: Font.DemiBold
                maximumLineCount: 1
                elide: Text.ElideRight
                Layout.maximumWidth: 220
            }

            Rectangle {
                visible: !!(card.req && card.req.gitBranch)
                implicitWidth: Math.min(100, apprBranchTxt.implicitWidth + 10)
                implicitHeight: 18
                radius: 5
                clip: true
                color: Theme.surfaceCard

                Text {
                    id: apprBranchTxt
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, 90)
                    horizontalAlignment: Text.AlignHCenter
                    text: card.req && card.req.gitBranch ? String(card.req.gitBranch) : ""
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                visible: card.queueCount > 1
                implicitWidth: apprQueueTxt.implicitWidth + 10
                implicitHeight: 18
                radius: 5
                color: Theme.islandPill

                Text {
                    id: apprQueueTxt
                    anchors.centerIn: parent
                    text: "1/" + card.queueCount
                    color: Theme.accent
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Bold
                }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                visible: card.isBypassSandbox
                implicitWidth: apprHostTxt.implicitWidth + 10
                implicitHeight: 18
                radius: 5
                color: Theme.alpha(Theme.red, 0.17)

                Text {
                    id: apprHostTxt
                    anchors.centerIn: parent
                    text: "HOST"
                    color: Theme.red
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Bold
                }
            }

            Rectangle {
                implicitWidth: apprRiskTxt.implicitWidth + 10
                implicitHeight: 18
                radius: 5
                color: Theme.alpha(card.riskCol, 0.13)

                Text {
                    id: apprRiskTxt
                    anchors.centerIn: parent
                    text: card.riskLvl.toUpperCase() + (card.riskScore > 0 ? (" · " + card.riskScore) : "")
                    color: card.riskCol
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Bold
                }
            }
        }

        // Row 2: Summary & risk reasons
        ColumnLayout {
            Layout.fillWidth: true
            visible: card.toolSummary.length > 0 || card.riskReasonsText.length > 0
            spacing: 2

            Text {
                visible: card.toolSummary.length > 0
                Layout.fillWidth: true
                text: card.toolSummary
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Medium
                maximumLineCount: 1
                elide: Text.ElideRight
            }

            Text {
                visible: card.riskReasonsText.length > 0
                Layout.fillWidth: true
                text: card.riskReasonsText
                color: card.riskLvl === "medium" ? Theme.yellow : Theme.pink
                font.family: Theme.fontUI
                font.pixelSize: 10
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
        }

        // Row 3: Scrollable command / diff preview well (never pushes buttons off-screen)
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(110, previewCol.implicitHeight + 14)
            radius: Theme.radiusMd
            clip: true
            color: Theme.alpha(Theme.textOnAccent, 0.22)
            border.width: 1
            border.color: Theme.alpha(Theme.textPrimary, 0.07)

            Flickable {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.topMargin: 7
                anchors.bottomMargin: 7
                contentWidth: width
                contentHeight: previewCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                ColumnLayout {
                    id: previewCol
                    width: parent.width
                    spacing: Theme.spaceXs

                    Text {
                        Layout.fillWidth: true
                        text: card.bodyPreview
                        color: Theme.textPrimary
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                        wrapMode: Text.WrapAnywhere
                    }

                    Text {
                        visible: card.diffPrev !== null
                        Layout.fillWidth: true
                        text: card.diffPrev
                            ? ("+" + (card.diffPrev.addedLines || 0) + " / -" + (card.diffPrev.removedLines || 0)
                                + (card.diffSnippet.length > 0 ? ("\n" + card.diffSnippet) : ""))
                            : ""
                        color: Theme.textSecondary
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        wrapMode: Text.WrapAnywhere
                    }
                }
            }
        }

        // Row 4: Action buttons
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            spacing: 8

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                implicitHeight: 28
                radius: Theme.radiusMd
                color: apprApproveMouse.containsMouse ? Theme.alpha(Theme.green, 0.25) : Theme.alpha(Theme.green, 0.14)
                Behavior on color { ColorAnimation { duration: 110 } }

                RowLayout {
                    anchors.centerIn: parent
                    spacing: Theme.spaceSm
                    Text { text: "✓  Approve"; color: Theme.green; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.DemiBold }
                    Text { text: "Super+↵"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium }
                }

                MouseArea {
                    id: apprApproveMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.triggerOption(0)
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                implicitHeight: 28
                radius: Theme.radiusMd
                color: apprDenyMouse.containsMouse ? Theme.alpha(Theme.red, 0.25) : Theme.alpha(Theme.red, 0.14)
                Behavior on color { ColorAnimation { duration: 110 } }

                RowLayout {
                    anchors.centerIn: parent
                    spacing: Theme.spaceSm
                    Text { text: "×  Deny"; color: Theme.red; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.DemiBold }
                    Text { text: "Super+⌫"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium }
                }

                MouseArea {
                    id: apprDenyMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.triggerOption(1)
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                implicitHeight: 28
                radius: Theme.radiusMd
                color: apprGotoMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.17) : Theme.alpha(Theme.textPrimary, 0.09)
                Behavior on color { ColorAnimation { duration: 110 } }

                RowLayout {
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, parent.width - 14)
                    spacing: Theme.spaceSm
                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: "↗  " + card.gotoLabel
                        color: apprGotoMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: apprGotoMouse.containsMouse ? Font.DemiBold : Font.Medium
                        elide: Text.ElideRight
                    }
                    Text { text: "Super+\\"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium }
                }

                MouseArea {
                    id: apprGotoMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.triggerOption(2)
                }
            }
        }
    }
}
