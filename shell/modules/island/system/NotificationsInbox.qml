import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Widgets
import "../../../config"
import "../../../services"

// Notifications inbox + pending AGY approvals & questions cards.
Item {
    id: inbox

    readonly property real contentHeight: notifsCol.implicitHeight
    readonly property var pendingApprovalsList: MissionControlService.pendingApprovals || []
    readonly property var pendingQuestionsList: MissionControlService.pendingQuestions || []

    function isApprovalBypassSandbox(req) {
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

    Flickable {
        anchors.fill: parent
        contentHeight: notifsCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        visible: NotifService.count > 0 || inbox.pendingApprovalsList.length > 0 || inbox.pendingQuestionsList.length > 0

        ColumnLayout {
            id: notifsCol
            width: parent.width
            spacing: 7

            // Pending CLI/App Approvals
            Repeater {
                model: inbox.pendingApprovalsList

                delegate: Rectangle {
                    id: apprRow
                    required property var modelData
                    readonly property string rLvl: (modelData && modelData.risk && modelData.risk.level) ? String(modelData.risk.level).toLowerCase() : "medium"
                    readonly property bool isHost: inbox.isApprovalBypassSandbox(modelData)
                    readonly property color rCol: (isHost || rLvl === "critical" || rLvl === "high") ? Theme.red : (rLvl === "medium" ? Theme.yellow : Theme.accent)
                    readonly property color rTint: Theme.alpha(rCol, 0.13)

                    Layout.fillWidth: true
                    implicitHeight: apprCol.implicitHeight + 16
                    radius: Theme.radiusLg
                    clip: true
                    color: Theme.alpha(Theme.textPrimary, 0.07)
                    border.width: 1
                    border.color: Theme.hairline

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: 5
                        anchors.top: parent.top
                        anchors.topMargin: 8
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 8
                        width: 3
                        radius: 1.5
                        color: apprRow.isHost ? Theme.red : apprRow.rCol
                    }

                    ColumnLayout {
                        id: apprCol
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.topMargin: 8
                        anchors.leftMargin: 14
                        anchors.rightMargin: 9
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                width: 22
                                height: 22
                                radius: Theme.radiusSm
                                color: apprRow.rTint

                                Text {
                                    anchors.centerIn: parent
                                    text: apprRow.isHost ? "󰒃" : "󰆍"
                                    color: apprRow.rCol
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 11
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 4

                                Text {
                                    text: String(apprRow.modelData.toolName || "Tool")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: "· " + String(apprRow.modelData.workspaceName || "CLI")
                                    color: Theme.textSubtext0
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                implicitWidth: rBadgeTxt.implicitWidth + 10
                                implicitHeight: 17
                                radius: 5
                                color: apprRow.rTint

                                Text {
                                    id: rBadgeTxt
                                    anchors.centerIn: parent
                                    text: apprRow.isHost ? "HOST" : apprRow.rLvl.toUpperCase()
                                    color: apprRow.rCol
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: apprCmdTxt.implicitHeight + 12
                            radius: 7
                            color: Theme.alpha(Theme.textOnAccent, 0.22)
                            border.width: 1
                            border.color: Theme.alpha(Theme.textPrimary, 0.07)
                            clip: true

                            Text {
                                id: apprCmdTxt
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                text: String(apprRow.modelData.commandLine || apprRow.modelData.targetFile || "Requires approval")
                                color: Theme.alpha(Theme.textSecondary, 0.85)
                                font.family: Theme.fontIcon
                                font.pixelSize: 10
                                wrapMode: Text.WrapAnywhere
                                maximumLineCount: 3
                                elide: Text.ElideRight
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: false
                            spacing: 6

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                implicitHeight: 24
                                radius: 7
                                color: aOkMouse.containsMouse ? Theme.successTintHover : Theme.successTint
                                Behavior on color { ColorAnimation { duration: 110 } }

                                Text {
                                    anchors.centerIn: parent
                                    text: "✓ Approve"
                                    color: Theme.green
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                                MouseArea {
                                    id: aOkMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SearchService.approveRequest(apprRow.modelData)
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                implicitHeight: 24
                                radius: 7
                                color: aDenyMouse.containsMouse ? Theme.dangerTintHover : Theme.dangerTint
                                Behavior on color { ColorAnimation { duration: 110 } }

                                Text {
                                    anchors.centerIn: parent
                                    text: "× Deny"
                                    color: Theme.red
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                                MouseArea {
                                    id: aDenyMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SearchService.denyRequest(apprRow.modelData)
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                implicitHeight: 24
                                radius: 7
                                color: aGotoMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.17) : Theme.alpha(Theme.textPrimary, 0.09)
                                Behavior on color { ColorAnimation { duration: 110 } }

                                Text {
                                    anchors.centerIn: parent
                                    width: Math.min(implicitWidth, parent.width - 8)
                                    horizontalAlignment: Text.AlignHCenter
                                    text: "↗ " + (SearchService.approvalSourceLabel(apprRow.modelData) || "CLI")
                                    color: aGotoMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }
                                MouseArea {
                                    id: aGotoMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SearchService.goToApprovalSource(apprRow.modelData)
                                }
                            }
                        }
                    }
                }
            }

            // Pending CLI/App Questions
            Repeater {
                model: inbox.pendingQuestionsList

                delegate: Rectangle {
                    id: qCard
                    required property var modelData
                    readonly property var firstQ: (qCard.modelData && Array.isArray(qCard.modelData.questions) && qCard.modelData.questions.length > 0)
                        ? qCard.modelData.questions[0]
                        : null
                    readonly property var qOpts: (firstQ && Array.isArray(firstQ.options)) ? firstQ.options : []

                    Layout.fillWidth: true
                    implicitHeight: qCardCol.implicitHeight + 16
                    radius: Theme.radiusLg
                    clip: true
                    color: Theme.alpha(Theme.textPrimary, 0.07)
                    border.width: 1
                    border.color: Theme.hairline

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: 5
                        anchors.top: parent.top
                        anchors.topMargin: 8
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 8
                        width: 3
                        radius: 1.5
                        color: Theme.accent
                    }

                    ColumnLayout {
                        id: qCardCol
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.topMargin: 8
                        anchors.leftMargin: 14
                        anchors.rightMargin: 9
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                width: 22
                                height: 22
                                radius: Theme.radiusSm
                                color: Theme.alpha(Theme.accent, 0.13)

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰋗"
                                    color: Theme.accent
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 12
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 4

                                Text {
                                    text: "Question"
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: "· " + String((qCard.modelData && qCard.modelData.workspaceName) || "CLI")
                                    color: Theme.textSubtext0
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                implicitWidth: qBadgeTxt.implicitWidth + 10
                                implicitHeight: 17
                                radius: 5
                                color: Theme.alpha(Theme.accent, 0.13)

                                Text {
                                    id: qBadgeTxt
                                    anchors.centerIn: parent
                                    text: "ASK"
                                    color: Theme.accent
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: qCard.firstQ ? String(qCard.firstQ.question || "Agent question") : "Agent question"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: qCard.qOpts.length > 0
                            spacing: 4

                            Repeater {
                                model: qCard.qOpts.slice(0, 4)

                                delegate: Rectangle {
                                    id: qOpt
                                    required property var modelData
                                    required property int index
                                    Layout.fillWidth: true
                                    implicitHeight: qOptRow.implicitHeight + 10
                                    radius: 7
                                    color: qOptMouse.containsMouse ? Theme.accentTint : Theme.alpha(Theme.textOnAccent, 0.20)
                                    border.width: 1
                                    border.color: qOptMouse.containsMouse ? Theme.alpha(Theme.accent, 0.33) : Theme.alpha(Theme.textPrimary, 0.07)

                                    Behavior on color { ColorAnimation { duration: 110 } }
                                    Behavior on border.color { ColorAnimation { duration: 110 } }

                                    RowLayout {
                                        id: qOptRow
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 8
                                        spacing: 6

                                        Rectangle {
                                            width: 16
                                            height: 16
                                            radius: Theme.radiusXs
                                            color: qOptMouse.containsMouse ? Theme.alpha(Theme.accent, 0.22) : Theme.surfaceChip

                                            Text {
                                                anchors.centerIn: parent
                                                text: String(qOpt.index + 1)
                                                color: Theme.accent
                                                font.family: Theme.fontUI
                                                font.pixelSize: 9
                                                font.weight: Font.Bold
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: String(qOpt.modelData || "")
                                            color: qOptMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 10
                                            font.weight: Font.Medium
                                            elide: Text.ElideRight
                                        }
                                    }

                                    MouseArea {
                                        id: qOptMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: MissionControlService.resolveQuestion(qCard.modelData.id, [String(qOpt.modelData || "")], false, false)
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                implicitWidth: qCardCliTxt.implicitWidth + 14
                                implicitHeight: 24
                                radius: 7
                                color: qCardCliMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.17) : Theme.alpha(Theme.textPrimary, 0.09)
                                Behavior on color { ColorAnimation { duration: 110 } }

                                Text {
                                    id: qCardCliTxt
                                    anchors.centerIn: parent
                                    text: "↗ In CLI"
                                    color: qCardCliMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }
                                MouseArea {
                                    id: qCardCliMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: MissionControlService.resolveQuestion(qCard.modelData.id, [], false, true)
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitWidth: qCardSkipTxt.implicitWidth + 14
                                implicitHeight: 24
                                radius: 7
                                color: qCardSkipMouse.containsMouse ? Theme.warnTint : Theme.surfaceCard
                                Behavior on color { ColorAnimation { duration: 110 } }

                                Text {
                                    id: qCardSkipTxt
                                    anchors.centerIn: parent
                                    text: "Skip"
                                    color: qCardSkipMouse.containsMouse ? Theme.yellow : Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }
                                MouseArea {
                                    id: qCardSkipMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: MissionControlService.resolveQuestion(qCard.modelData.id, [], true, false)
                                }
                            }
                        }
                    }
                }
            }

            // Desktop Notifications
            Repeater {
                model: NotifService.notifications

                delegate: Rectangle {
                    id: nCard
                    required property var modelData
                    readonly property string resolvedIcon: (modelData && modelData.appIcon) ? Quickshell.iconPath(modelData.appIcon, true) : ""
                    readonly property bool isCritical: !!(modelData && modelData.urgency === NotificationUrgency.Critical)

                    Layout.fillWidth: true
                    implicitHeight: nCol.implicitHeight + 16
                    radius: Theme.radiusLg
                    clip: true
                    color: Theme.alpha(Theme.textPrimary, 0.07)
                    border.width: 1
                    border.color: Theme.hairline

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: 5
                        anchors.top: parent.top
                        anchors.topMargin: 8
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 8
                        width: 3
                        radius: 1.5
                        color: nCard.isCritical ? Theme.red : Theme.accent
                    }

                    ColumnLayout {
                        id: nCol
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.topMargin: 8
                        anchors.leftMargin: 14
                        anchors.rightMargin: 9
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 7

                            Rectangle {
                                Layout.alignment: Qt.AlignTop
                                width: 22
                                height: 22
                                radius: Theme.radiusSm
                                color: nCard.isCritical ? Theme.alpha(Theme.red, 0.13) : Theme.surfaceChip

                                IconImage {
                                    anchors.centerIn: parent
                                    width: 14
                                    height: 14
                                    visible: nCard.resolvedIcon.length > 0
                                    source: nCard.resolvedIcon
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: nCard.resolvedIcon.length === 0
                                    text: "󰂚"
                                    color: nCard.isCritical ? Theme.red : Theme.accent
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 12
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    text: String(nCard.modelData.summary || nCard.modelData.appName || "Notification")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: !!(nCard.modelData.appName && nCard.modelData.summary)
                                    text: String(nCard.modelData.appName || "")
                                    color: Theme.textSubtext0
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    font.weight: Font.Medium
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                Layout.alignment: Qt.AlignTop
                                implicitWidth: 20
                                implicitHeight: 20
                                radius: Theme.radiusSm
                                color: nCloseMouse.containsMouse ? Theme.alpha(Theme.red, 0.18) : "transparent"
                                Behavior on color { ColorAnimation { duration: 110 } }

                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: nCloseMouse.containsMouse ? Theme.red : Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }
                                MouseArea {
                                    id: nCloseMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: NotifService.dismiss(nCard.modelData)
                                }
                            }
                        }

                        Text {
                            visible: !!(nCard.modelData.body && nCard.modelData.body.length > 0)
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                            text: nCard.modelData.body || ""
                            color: Theme.alpha(Theme.textSecondary, 0.80)
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 5
                            visible: !!(nCard.modelData.actions && nCard.modelData.actions.length > 0)
                            Repeater {
                                model: (nCard.modelData && nCard.modelData.actions) ? nCard.modelData.actions : []
                                delegate: Rectangle {
                                    required property var modelData
                                    implicitWidth: actTxt.implicitWidth + 14
                                    implicitHeight: 24
                                    radius: 7
                                    color: actMouse.containsMouse ? Theme.alpha(Theme.accent, 0.21) : Theme.alpha(Theme.accent, 0.13)
                                    Behavior on color { ColorAnimation { duration: 110 } }

                                    Text {
                                        id: actTxt
                                        anchors.centerIn: parent
                                        text: modelData.text || "Open"
                                        color: Theme.accent
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                    }
                                    MouseArea {
                                        id: actMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            modelData.invoke();
                                            NotifService.dismiss(nCard.modelData);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
