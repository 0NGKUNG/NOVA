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
    property bool _clearingAll: false

    // Matches sender/site keywords for web notifications (e.g. Zen Browser) so Gmail/IG/YouTube/etc. get distinct icons
    function notifVisual(n) {
        if (!n) return { icon: "󰂚", color: Theme.accent, bg: Theme.alpha(Theme.textPrimary, 0.08), custom: false };
        const isCrit = n.urgency === NotificationUrgency.Critical;
        const app = String(n.appName || "").toLowerCase();
        const hay = (app + " " + String(n.summary || "") + " " + String(n.body || "")).toLowerCase();
        const isBrowser = app.indexOf("zen") !== -1 || app.indexOf("firefox") !== -1 || app.indexOf("chrom") !== -1 || app.indexOf("brave") !== -1;

        if (/\b(gmail|mail|outlook|proton|yahoo mail|email|inbox)\b/.test(hay))
            return { icon: "󰇮", color: Theme.red, bg: Theme.alpha(Theme.red, 0.14), custom: true };
        if (/\b(instagram|ig)\b/.test(hay))
            return { icon: "󰋾", color: Theme.pink, bg: Theme.alpha(Theme.pink, 0.14), custom: true };
        if (/\b(youtube|youtu\.be)\b/.test(hay))
            return { icon: "󰗃", color: Theme.red, bg: Theme.alpha(Theme.red, 0.14), custom: true };
        if (/\bdiscord\b/.test(hay))
            return { icon: "", color: Theme.lavender, bg: Theme.alpha(Theme.lavender, 0.14), custom: true };
        if (/\bgithub\b/.test(hay))
            return { icon: "󰊤", color: Theme.textPrimary, bg: Theme.alpha(Theme.textPrimary, 0.10), custom: true };
        if (/\b(twitter|x\.com)\b/.test(hay))
            return { icon: "󰕄", color: Theme.accent, bg: Theme.alpha(Theme.accent, 0.14), custom: true };
        if (/\b(telegram|whatsapp|messenger|line)\b/.test(hay))
            return { icon: "󰭹", color: Theme.green, bg: Theme.alpha(Theme.green, 0.14), custom: true };
        if (/\b(spotify|music)\b/.test(hay))
            return { icon: "󰓇", color: Theme.green, bg: Theme.alpha(Theme.green, 0.14), custom: true };
        if (/\bbattery\b/.test(hay))
            return { icon: "󰁺", color: isCrit ? Theme.red : Theme.yellow, bg: Theme.alpha(isCrit ? Theme.red : Theme.yellow, 0.15), custom: true };
        if (isBrowser)
            return { icon: "󰖟", color: Theme.accent, bg: Theme.alpha(Theme.accent, 0.12), custom: false };

        return {
            icon: "󰂚",
            color: isCrit ? Theme.red : Theme.accent,
            bg: isCrit ? Theme.alpha(Theme.red, 0.16) : Theme.alpha(Theme.textPrimary, 0.08),
            custom: false
        };
    }

    function clearAllAnimated() {
        const count = notifRepeater.count;
        if (count <= 0) {
            NotifService.clearAll();
            return;
        }
        if (inbox._clearingAll) return;
        inbox._clearingAll = true;
        for (let i = 0; i < count; i++) {
            const item = notifRepeater.itemAt(i);
            if (item && typeof item.startDismiss === "function") {
                item.startDismiss(i * 45, true);
            }
        }
        clearAllTimer.interval = count * 45 + 280;
        clearAllTimer.restart();
    }

    Timer {
        id: clearAllTimer
        repeat: false
        onTriggered: {
            inbox._clearingAll = false;
            NotifService.clearAll();
        }
    }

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
                id: notifRepeater
                model: NotifService.notifications

                delegate: Rectangle {
                    id: nCard
                    required property var modelData
                    readonly property string resolvedIcon: (modelData && modelData.appIcon) ? Quickshell.iconPath(modelData.appIcon, true) : ""
                    readonly property string _appLower: (modelData && modelData.appName) ? String(modelData.appName).toLowerCase() : ""
                    readonly property bool isBrowserApp: _appLower.indexOf("zen") !== -1 || _appLower.indexOf("firefox") !== -1 || _appLower.indexOf("chrom") !== -1 || _appLower.indexOf("brave") !== -1
                    readonly property bool isCritical: !!(modelData && modelData.urgency === NotificationUrgency.Critical)
                    readonly property var visual: inbox.notifVisual(modelData)
                    // Always prefer the sender's real app icon; only override browser notifications with site-specific glyphs
                    readonly property bool showAppImage: nCard.resolvedIcon.length > 0 && !(nCard.isBrowserApp && nCard.visual.custom)
                    property bool dismissing: false
                    property bool _partOfClearAll: false
                    property real _collapse: 0.0
                    property int _delayMs: 0

                    function startDismiss(delayMs, batchClear) {
                        if (nCard.dismissing) return;
                        nCard.dismissing = true;
                        nCard._delayMs = Math.max(0, Number(delayMs || 0));
                        nCard._partOfClearAll = !!batchClear;
                        nDismissAnim.start();
                    }

                    Layout.fillWidth: true
                    implicitHeight: Math.max(0, (nCol.implicitHeight + 18) * (1.0 - nCard._collapse))
                    radius: Theme.radiusLg
                    clip: true
                    opacity: 1.0
                    scale: 1.0
                    transformOrigin: Item.Center
                    color: nCardMouse.containsMouse
                        ? Theme.alpha(Theme.textPrimary, 0.09)
                        : Theme.alpha(Theme.textPrimary, 0.055)
                    Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.InOutSine } }

                    transform: Translate {
                        id: nSlide
                        x: 0
                    }

                    SequentialAnimation {
                        id: nDismissAnim
                        PauseAnimation { duration: nCard._delayMs }
                        ParallelAnimation {
                            NumberAnimation { target: nSlide; property: "x"; to: 56; duration: 240; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.32, 0.0, 0.67, 0.0, 1.0, 1.0] }
                            NumberAnimation { target: nCard; property: "opacity"; to: 0.0; duration: 190; easing.type: Easing.OutSine }
                            NumberAnimation { target: nCard; property: "scale"; to: 0.94; duration: 220; easing.type: Easing.InOutCubic }
                            SequentialAnimation {
                                PauseAnimation { duration: 90 }
                                NumberAnimation { target: nCard; property: "_collapse"; to: 1.0; duration: 210; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
                            }
                        }
                        ScriptAction {
                            script: {
                                if (!nCard._partOfClearAll) {
                                    NotifService.dismiss(nCard.modelData);
                                }
                            }
                        }
                    }

                    MouseArea {
                        id: nCardMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                    }

                    ColumnLayout {
                        id: nCol
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.topMargin: 9
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: actionsFlow.visible ? 6 : 0

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            // Larger 32px icon aligned to the 2-line header; stays fixed on multi-line wraps
                            Rectangle {
                                Layout.alignment: Qt.AlignTop
                                width: 32
                                height: 32
                                radius: 9
                                color: nCard.visual.bg

                                IconImage {
                                    anchors.centerIn: parent
                                    width: 19
                                    height: 19
                                    visible: nCard.showAppImage
                                    source: nCard.resolvedIcon
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: !nCard.showAppImage
                                    text: nCard.visual.icon
                                    color: nCard.visual.color
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 15
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignVCenter
                                        text: String(nCard.modelData.summary || nCard.modelData.appName || "Notification")
                                        color: Theme.textPrimary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                        maximumLineCount: 1
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        visible: !!(nCard.modelData.appName && nCard.modelData.summary)
                                        Layout.alignment: Qt.AlignVCenter
                                        text: String(nCard.modelData.appName || "")
                                        color: Theme.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                        font.weight: Font.Medium
                                        maximumLineCount: 1
                                    }
                                }

                                Text {
                                    visible: !!(nCard.modelData.body && nCard.modelData.body.length > 0)
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    lineHeight: 1.2
                                    text: nCard.modelData.body || ""
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                }
                            }

                            Rectangle {
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: 6
                                width: 20
                                height: 20
                                radius: 6
                                color: nCloseMouse.containsMouse ? Theme.alpha(Theme.red, 0.18) : "transparent"
                                opacity: (nCardMouse.containsMouse || nCloseMouse.containsMouse) ? 1.0 : 0.45
                                Behavior on color { ColorAnimation { duration: 120 } }
                                Behavior on opacity { NumberAnimation { duration: 120 } }

                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: nCloseMouse.containsMouse ? Theme.red : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }
                                MouseArea {
                                    id: nCloseMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: nCard.startDismiss()
                                }
                            }
                        }

                        Flow {
                            id: actionsFlow
                            Layout.fillWidth: true
                            Layout.leftMargin: 42
                            spacing: 5
                            visible: !!(nCard.modelData.actions && nCard.modelData.actions.length > 0)
                            Repeater {
                                model: (nCard.modelData && nCard.modelData.actions) ? nCard.modelData.actions : []
                                delegate: Rectangle {
                                    required property var modelData
                                    implicitWidth: actTxt.implicitWidth + 14
                                    implicitHeight: 22
                                    radius: 6
                                    color: actMouse.containsMouse ? Theme.alpha(Theme.accent, 0.22) : Theme.alpha(Theme.accent, 0.12)
                                    Behavior on color { ColorAnimation { duration: 120 } }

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
                                            nCard.startDismiss();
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
