import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Slim "/usage" Drawer coordinating auth strip, AgentQuotaCard grid, and AgentContextTelemetryCard.
Item {
    id: usageRoot

    required property var controller
    required property var session
    required property bool isSessionLive
    required property string activeModelLabel
    property int clockTick: 0

    readonly property int authStripHeight: (NovaDaemon.agyAuthBusy || NovaDaemon.agyAuthError.length > 0) ? 30 : 0

    implicitHeight: Math.min(320, (usageRoot.groupedWindows.length > 0 ? 312 : 192) + (usageRoot.authStripHeight > 0 ? usageRoot.authStripHeight + 9 : 0))

    Timer {
        interval: 30000
        repeat: true
        running: usageRoot.visible
        onTriggered: usageRoot.clockTick += 1
    }

    readonly property int ctxUsed: (usageRoot.session && usageRoot.session.contextUsedTokens)
        ? Number(usageRoot.session.contextUsedTokens)
        : 0
    readonly property int ctxWindow: (usageRoot.session && usageRoot.session.contextWindowTokens)
        ? Number(usageRoot.session.contextWindowTokens)
        : 0
    readonly property int ctxPct: usageRoot.ctxWindow > 0
        ? Math.min(100, Math.max(0, Math.round((usageRoot.ctxUsed / usageRoot.ctxWindow) * 100)))
        : 0
    readonly property int turnsCount: usageRoot.session ? NovaDaemon.asList(usageRoot.session.turns).length : 0

    readonly property var groupedWindows: {
        const raw = NovaDaemon.agyUsage ? NovaDaemon.asList(NovaDaemon.agyUsage.windows) : [];
        if (raw.length === 0) return [];
        const order = [];
        const map = {};
        for (let i = 0; i < raw.length; i++) {
            const w = raw[i];
            if (!w) continue;
            const gName = String(w.group || "Account Quota");
            if (!map[gName]) {
                map[gName] = [];
                order.push(gName);
            }
            map[gName].push(w);
        }
        const out = [];
        for (let j = 0; j < order.length; j++) {
            const name = order[j];
            const items = map[name].slice();
            items.sort((a, b) => {
                const ar = String(a.window || "") === "weekly" ? 0 : 1;
                const br = String(b.window || "") === "weekly" ? 0 : 1;
                return ar - br;
            });
            out.push({ group: name, items: items });
        }
        return out;
    }

    function groupDisplayTitle(raw) {
        const s = String(raw || "").trim();
        if (s.toLowerCase() === "claude and gpt models") return "Claude & GPT Models";
        return s;
    }

    function focusModal() {
        usageKeyHost.forceActiveFocus();
    }

    onVisibleChanged: {
        if (visible) Qt.callLater(() => usageKeyHost.forceActiveFocus());
    }

    FocusScope {
        id: usageKeyHost
        width: 0
        height: 0
        focus: usageRoot.visible

        Keys.onPressed: event => {
            if (event.key === Qt.Key_R || event.key === Qt.Key_F5) {
                NovaDaemon.refreshAgyUsage(true);
                usageRoot.controller.showCliToast("Refreshing quota...");
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Q) {
                usageRoot.controller.closePopover();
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
        spacing: usageRoot.authStripHeight > 0 ? 6 : 9

        // 1. Header Row
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 22
            Layout.minimumHeight: 22
            Layout.maximumHeight: 22
            Layout.leftMargin: 2
            Layout.rightMargin: 2
            spacing: 8

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: "Usage & Quota"
                color: Theme.textSubtle
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            Rectangle {
                visible: NovaDaemon.agyAccountTier.length > 0 && NovaDaemon.agyAccountEmail.length > 0
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: tierLbl.implicitWidth + 12
                height: 18
                radius: 5
                color: Theme.accentTint

                Text {
                    id: tierLbl
                    anchors.centerIn: parent
                    text: NovaDaemon.agyAccountTier
                    color: Theme.link
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Medium
                }
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: NovaDaemon.agyAccountEmail.length > 0 ? NovaDaemon.agyAccountEmail : "Signed out"
                color: NovaDaemon.agyAccountEmail.length > 0 ? Theme.textStrong : Theme.textWarmNote
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Medium
                elide: Text.ElideRight
                Layout.maximumWidth: 230
            }

            Text {
                visible: NovaDaemon.agyCliVersion.length > 0
                Layout.alignment: Qt.AlignVCenter
                text: "v" + NovaDaemon.agyCliVersion
                color: Theme.textMetaDim
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            Item { Layout.fillWidth: true }

            Text {
                visible: NovaDaemon.agyUsageLoading && !!NovaDaemon.agyUsage
                Layout.alignment: Qt.AlignVCenter
                text: "Syncing…"
                color: Theme.link
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: switchLbl.implicitWidth + 12
                height: 22
                radius: 6
                opacity: NovaDaemon.agyAuthBusy ? 0.5 : 1.0
                color: switchMouse.containsMouse ? Theme.surfaceChip : "transparent"

                Text {
                    id: switchLbl
                    anchors.centerIn: parent
                    text: NovaDaemon.agyAccountEmail.length > 0 ? "Switch" : "Sign in"
                    color: switchMouse.containsMouse ? Theme.textStrong : Theme.link
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: switchMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !NovaDaemon.agyAuthBusy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        NovaDaemon.startAgyLogin(res => {
                            if (res && res.status === "completed") usageRoot.controller.showCliToast("Signed in");
                            else if (res && res.error) usageRoot.controller.showCliToast(String(res.error));
                        });
                    }
                }
            }

            Rectangle {
                visible: NovaDaemon.agyAccountEmail.length > 0
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: logoutLbl.implicitWidth + 12
                height: 22
                radius: 6
                opacity: NovaDaemon.agyAuthBusy ? 0.5 : 1.0
                color: logoutMouse.containsMouse ? Theme.dangerTint : "transparent"

                Text {
                    id: logoutLbl
                    anchors.centerIn: parent
                    text: "Logout"
                    color: logoutMouse.containsMouse ? Theme.redSoft : Theme.textSubtle
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: logoutMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !NovaDaemon.agyAuthBusy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        NovaDaemon.logoutAgyAccount(res => {
                            usageRoot.controller.showCliToast(res && res.ok ? "Signed out of AGY" : ((res && res.error) || "Logout failed"));
                        });
                    }
                }
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: refLbl.implicitWidth + 12
                height: 22
                radius: 6
                color: refMouse.containsMouse ? Theme.surfaceChip : "transparent"

                Text {
                    id: refLbl
                    anchors.centerIn: parent
                    text: "↻ Refresh"
                    color: refMouse.containsMouse ? Theme.textStrong : Theme.textSubtle
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: refMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        NovaDaemon.refreshAgyAccount();
                        NovaDaemon.refreshAgyUsage(true);
                        usageRoot.controller.showCliToast("Refreshing quota…");
                        usageKeyHost.forceActiveFocus();
                    }
                }
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: "Esc"
                color: Theme.textMetaDim
                font.family: Theme.fontUI
                font.pixelSize: 10
            }
        }

        // 1b. Auth status / error strip
        Rectangle {
            visible: NovaDaemon.agyAuthBusy || NovaDaemon.agyAuthError.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: usageRoot.authStripHeight
            radius: 8
            color: Theme.surfaceCodeHeader

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: NovaDaemon.agyAuthBusy
                        ? (NovaDaemon.agyAuthStatus || "Working…")
                        : NovaDaemon.agyAuthError
                    color: NovaDaemon.agyAuthBusy ? Theme.textBody : Theme.red
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }

                Text {
                    visible: NovaDaemon.agyAuthLoggingIn && NovaDaemon.agyAuthUrl.length > 0
                    text: "Open browser"
                    color: openUrlMouse.containsMouse ? Theme.textPrimary : Theme.link
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Medium

                    MouseArea {
                        id: openUrlMouse
                        anchors.fill: parent
                        anchors.margins: -3
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const url = String(NovaDaemon.agyAuthUrl || "").trim();
                            if (/^https?:\/\//i.test(url)) Quickshell.execDetached(["xdg-open", url]);
                        }
                    }
                }

                Text {
                    visible: NovaDaemon.agyAuthLoggingIn
                    text: "Cancel"
                    color: cancelAuthMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10

                    MouseArea {
                        id: cancelAuthMouse
                        anchors.fill: parent
                        anchors.margins: -3
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            NovaDaemon.cancelAgyLogin();
                            usageKeyHost.forceActiveFocus();
                        }
                    }
                }

                Text {
                    visible: !NovaDaemon.agyAuthBusy && NovaDaemon.agyAuthError.length > 0
                    text: "×"
                    color: clrErrMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 13

                    MouseArea {
                        id: clrErrMouse
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NovaDaemon.agyAuthError = ""
                    }
                }
            }
        }

        // 2. Quota Cards Row
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            RowLayout {
                anchors.fill: parent
                visible: usageRoot.groupedWindows.length > 0
                spacing: 10

                Repeater {
                    model: usageRoot.groupedWindows

                    delegate: AgentQuotaCard {
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        groupTitle: usageRoot.groupDisplayTitle(modelData.group)
                        items: modelData.items
                        groupIndex: index
                        clockTick: usageRoot.clockTick
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: usageRoot.groupedWindows.length === 0 && NovaDaemon.agyUsageLoading
                text: "Fetching live quota from AGY…"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }

            Column {
                anchors.centerIn: parent
                visible: usageRoot.groupedWindows.length === 0 && !NovaDaemon.agyUsageLoading && NovaDaemon.agyAccountEmail.length === 0
                spacing: 8

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Signed out of AGY"
                    color: Theme.textWarmNote
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    implicitWidth: sgnBtnLbl.implicitWidth + 20
                    height: 24
                    radius: 6
                    color: sgnBtnMouse.containsMouse ? Theme.accentTintHover : Theme.accentTint

                    Text {
                        id: sgnBtnLbl
                        anchors.centerIn: parent
                        text: "Sign in with Google"
                        color: Theme.link
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: sgnBtnMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !NovaDaemon.agyAuthBusy
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NovaDaemon.startAgyLogin(null)
                    }
                }
            }

            Column {
                anchors.centerIn: parent
                visible: usageRoot.groupedWindows.length === 0 && !NovaDaemon.agyUsageLoading && NovaDaemon.agyAccountEmail.length > 0
                spacing: 4

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: NovaDaemon.agyUsageError || "Quota unavailable"
                    color: Theme.red
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Press R to retry"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                }
            }
        }

        // 3. Session Context Telemetry Card
        AgentContextTelemetryCard {
            Layout.fillWidth: true
            session: usageRoot.session
            isSessionLive: usageRoot.isSessionLive
            activeModelLabel: usageRoot.activeModelLabel
            ctxUsed: usageRoot.ctxUsed
            ctxWindow: usageRoot.ctxWindow
            ctxPct: usageRoot.ctxPct
            turnsCount: usageRoot.turnsCount
            clockTick: usageRoot.clockTick
            updatedAt: (NovaDaemon.agyUsage && NovaDaemon.agyUsage.updatedAt) ? String(NovaDaemon.agyUsage.updatedAt) : ""
            onCompactRequested: {
                NovaDaemon.compactSession();
                usageRoot.controller.closePopover();
                usageRoot.controller.showCliToast("Running /compact…");
            }
        }
    }
}
