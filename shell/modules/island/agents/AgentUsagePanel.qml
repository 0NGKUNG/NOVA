import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Native Visual "/usage" Drawer — live AGY account quota & session context telemetry
// Pure QtQuick (ZERO QtQuick.Effects, ZERO borders, integer font.pixelSize only)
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
    readonly property int turnsCount: {
        if (!usageRoot.session) return 0;
        const ts = NovaDaemon.asList(usageRoot.session.turns);
        return ts.length;
    }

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

    function focusModal() {
        usageKeyHost.forceActiveFocus();
    }

    onVisibleChanged: {
        if (visible) Qt.callLater(() => usageKeyHost.forceActiveFocus());
    }

    function quotaColor(pct) {
        const p = Number(pct);
        if (isNaN(p) || p <= 0) return "#e68ba4";
        if (p >= 50) return "#9ad697";
        if (p >= 25) return "#f0d494";
        return "#e68ba4";
    }
    function quotaGradStart(pct) { return U.quotaGradStart(pct); }
    function quotaGradEnd(pct) { return U.quotaGradEnd(pct); }

    function groupDisplayTitle(raw) {
        const s = String(raw || "").trim();
        if (s.toLowerCase() === "claude and gpt models") return "Claude & GPT Models";
        return s;
    }

    function windowLabel(item) {
        const w = String((item && item.window) || "").toLowerCase();
        if (w === "5h") return "5-Hour Limit";
        if (w === "weekly") return "Weekly Limit";
        return String((item && item.name) || "Quota");
    }

    function pad2(n) {
        return n < 10 ? ("0" + n) : String(n);
    }

    function formatReset(isoStr) {
        if (!isoStr) return "Full capacity · ready";
        const dt = new Date(String(isoStr));
        const ms = dt.getTime() - Date.now();
        if (isNaN(dt.getTime())) return String(isoStr);
        if (ms <= 0) return "Resets soon";

        const totalMin = Math.max(1, Math.floor(ms / 60000));
        const days = Math.floor(totalMin / 1440);
        const hours = Math.floor((totalMin % 1440) / 60);
        const mins = totalMin % 60;

        let rel = "";
        if (days > 0) rel = days + "d " + hours + "h";
        else if (hours > 0) rel = hours + "h " + mins + "m";
        else rel = mins + "m";

        const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        const hhmm = usageRoot.pad2(dt.getHours()) + ":" + usageRoot.pad2(dt.getMinutes());
        if (days >= 1 || ms > 86400000) {
            return "Resets in " + rel + " · " + months[dt.getMonth()] + " " + dt.getDate() + " " + hhmm;
        }
        return "Resets in " + rel + " · " + hhmm;
    }

    function formatCompactTokens(n) {
        return U.formatCompactTokens(n);
    }

    function formatUpdatedAt(isoStr) {
        if (!isoStr) return "";
        const dt = new Date(String(isoStr));
        if (isNaN(dt.getTime())) return "";
        const diffSec = Math.max(0, Math.floor((Date.now() - dt.getTime()) / 1000));
        if (diffSec < 45) return "Updated just now";
        const mins = Math.floor(diffSec / 60);
        if (mins < 60) return "Updated " + mins + "m ago";
        return "Updated " + usageRoot.pad2(dt.getHours()) + ":" + usageRoot.pad2(dt.getMinutes());
    }

    FocusScope {
        id: usageKeyHost
        width: 0
        height: 0
        focus: usageRoot.visible

        Keys.onPressed: event => {
            if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
                const num = event.key - Qt.Key_1;
                if (num >= 0 && num < 8 && typeof IslandState !== "undefined") {
                    IslandState.selectTabIndex(num);
                    event.accepted = true;
                    return;
                }
            }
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
            if (U.isNavKey(event.key)) {
                event.accepted = true;
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: 8
        anchors.bottomMargin: 8
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: usageRoot.authStripHeight > 0 ? 6 : 9

        // 1. Header Row (clean ghost controls, 22px)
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
                color: "#8e96b3"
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
                color: "#1c89b4fa"

                Text {
                    id: tierLbl
                    anchors.centerIn: parent
                    text: NovaDaemon.agyAccountTier
                    color: "#7da8f0"
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Medium
                }
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: NovaDaemon.agyAccountEmail.length > 0 ? NovaDaemon.agyAccountEmail : "Signed out"
                color: NovaDaemon.agyAccountEmail.length > 0 ? "#bcc4de" : "#e6cd93"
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
                color: "#6a7390"
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            Item { Layout.fillWidth: true }

            Text {
                visible: NovaDaemon.agyUsageLoading && !!NovaDaemon.agyUsage
                Layout.alignment: Qt.AlignVCenter
                text: "Syncing…"
                color: "#7da8f0"
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: switchLbl.implicitWidth + 12
                height: 22
                radius: 6
                opacity: NovaDaemon.agyAuthBusy ? 0.5 : 1.0
                color: switchMouse.containsMouse ? "#16ffffff" : "transparent"

                Text {
                    id: switchLbl
                    anchors.centerIn: parent
                    text: NovaDaemon.agyAccountEmail.length > 0 ? "Switch" : "Sign in"
                    color: switchMouse.containsMouse ? "#bcc4de" : "#7da8f0"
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
                color: logoutMouse.containsMouse ? "#24f38ba8" : "transparent"

                Text {
                    id: logoutLbl
                    anchors.centerIn: parent
                    text: "Logout"
                    color: logoutMouse.containsMouse ? "#e68ba4" : "#8e96b3"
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
                color: refMouse.containsMouse ? "#16ffffff" : "transparent"

                Text {
                    id: refLbl
                    anchors.centerIn: parent
                    text: "↻ Refresh"
                    color: refMouse.containsMouse ? "#bcc4de" : "#8e96b3"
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
                color: "#646d8a"
                font.family: Theme.fontUI
                font.pixelSize: 10
            }
        }

        // 1b. Inline Sign-in / Auth Strip (borderless single row)
        Rectangle {
            visible: NovaDaemon.agyAuthBusy || NovaDaemon.agyAuthError.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: usageRoot.authStripHeight
            radius: 8
            color: "#2a141422"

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
                    color: NovaDaemon.agyAuthBusy ? "#a8b0cb" : Theme.red
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }

                Text {
                    visible: NovaDaemon.agyAuthLoggingIn && NovaDaemon.agyAuthUrl.length > 0
                    text: "Open browser"
                    color: openUrlMouse.containsMouse ? Theme.textPrimary : U.C.link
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
                            if (/^https?:\/\//i.test(url)) {
                                Quickshell.execDetached(["xdg-open", url]);
                            }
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

                    delegate: Rectangle {
                        id: gCard
                        required property var modelData
                        required property int index

                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 10
                        color: "#38161624"

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            anchors.topMargin: 12
                            anchors.bottomMargin: 12
                            spacing: 11

                            // Group title
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 7

                                Rectangle {
                                    Layout.alignment: Qt.AlignVCenter
                                    width: 7
                                    height: 7
                                    radius: 4
                                    color: gCard.index === 0 ? "#7da8f0" : "#bfa0eb"
                                }

                                Text {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    text: usageRoot.groupDisplayTitle(gCard.modelData.group)
                                    color: U.C.textStrong
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                            }

                            // Quota windows (weekly then 5h)
                            Repeater {
                                model: gCard.modelData.items

                                delegate: ColumnLayout {
                                    id: wItem
                                    required property var modelData
                                    readonly property int pct: Math.max(0, Math.min(100, Math.round(Number(wItem.modelData.remainingPercent || 0))))

                                    Layout.fillWidth: true
                                    spacing: 5

                                    RowLayout {
                                        Layout.fillWidth: true

                                        Text {
                                            Layout.fillWidth: true
                                            text: usageRoot.windowLabel(wItem.modelData)
                                            color: "#a6aec9"
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                        }

                                        Text {
                                            text: wItem.pct + "%"
                                            color: usageRoot.quotaColor(wItem.pct)
                                            font.family: Theme.fontUI
                                            font.pixelSize: 13
                                            font.weight: Font.DemiBold
                                        }
                                    }

                                    // Sleek horizontal quota bar
                                    Item {
                                        id: qTrackWrap
                                        Layout.fillWidth: true
                                        height: 10

                                        // Soft ambient bloom behind filled bar
                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            x: -1
                                            width: Math.min(qTrackWrap.width + 2, qFill.width + 2)
                                            height: 10
                                            radius: 5
                                            color: usageRoot.quotaColor(wItem.pct)
                                            opacity: wItem.pct > 0 ? 0.12 : 0.0
                                        }

                                        // Recessed dark track
                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width
                                            height: 6
                                            radius: 3
                                            color: "#5c080810"
                                        }

                                        // Gradient fill bar
                                        Rectangle {
                                            id: qFill
                                            anchors.verticalCenter: parent.verticalCenter
                                            x: 0
                                            width: wItem.pct > 0
                                                ? Math.max(6, qTrackWrap.width * (wItem.pct / 100.0))
                                                : 0
                                            height: 6
                                            radius: 3

                                            Behavior on width {
                                                NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                                            }

                                            gradient: Gradient {
                                                orientation: Gradient.Horizontal
                                                GradientStop {
                                                    position: 0.0
                                                    color: usageRoot.quotaGradStart(wItem.pct)
                                                }
                                                GradientStop {
                                                    position: 1.0
                                                    color: usageRoot.quotaGradEnd(wItem.pct)
                                                }
                                            }
                                        }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: usageRoot.clockTick >= 0 ? usageRoot.formatReset(wItem.modelData.resetsAt) : ""
                                        color: "#8a93b2"
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        elide: Text.ElideRight
                                    }
                                }
                            }

                            Item { Layout.fillHeight: true }
                        }
                    }
                }
            }

            // Loading state
            Text {
                anchors.centerIn: parent
                visible: usageRoot.groupedWindows.length === 0 && NovaDaemon.agyUsageLoading
                text: "Fetching live quota from AGY…"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }

            // Signed-out empty state
            Column {
                anchors.centerIn: parent
                visible: usageRoot.groupedWindows.length === 0 && !NovaDaemon.agyUsageLoading && NovaDaemon.agyAccountEmail.length === 0
                spacing: 8

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Signed out of AGY"
                    color: "#e6cd93"
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    implicitWidth: sgnBtnLbl.implicitWidth + 20
                    height: 24
                    radius: 6
                    color: sgnBtnMouse.containsMouse ? "#3889b4fa" : "#2489b4fa"

                    Text {
                        id: sgnBtnLbl
                        anchors.centerIn: parent
                        text: "Sign in with Google"
                        color: U.C.link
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

            // Error state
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

        // 3. Session Context Telemetry Card (exact 76px)
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 76
            Layout.minimumHeight: 76
            Layout.maximumHeight: 76
            radius: 10
            color: "#38161624"

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.topMargin: 10
                anchors.bottomMargin: 10
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: "Session Context"
                        color: U.C.textStrong
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }

                    Text {
                        text: "·"
                        color: "#5d6582"
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    Text {
                        text: usageRoot.activeModelLabel
                        color: "#8a93b2"
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        elide: Text.ElideRight
                        Layout.maximumWidth: 220
                    }

                    Item { Layout.fillWidth: true }

                    Text {
                        text: (usageRoot.session && usageRoot.ctxWindow > 0)
                            ? (usageRoot.formatCompactTokens(usageRoot.ctxUsed) + " / " + usageRoot.formatCompactTokens(usageRoot.ctxWindow) + " tokens · " + usageRoot.ctxPct + "%")
                            : "No active session"
                        color: usageRoot.ctxPct >= 88
                            ? "#e68ba4"
                            : (usageRoot.ctxPct >= 70 ? "#f0d494" : "#b2bad4")
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    Rectangle {
                        visible: !!usageRoot.session && !usageRoot.isSessionLive && usageRoot.ctxUsed > 0
                        Layout.leftMargin: 6
                        implicitWidth: cmpLbl.implicitWidth + 14
                        height: 20
                        radius: 5
                        color: cmpMouse.containsMouse ? "#2e89b4fa" : "#1c89b4fa"

                        Text {
                            id: cmpLbl
                            anchors.centerIn: parent
                            text: "Compact"
                            color: cmpMouse.containsMouse ? "#bcc4de" : "#7da8f0"
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: cmpMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                NovaDaemon.compactSession();
                                usageRoot.controller.closePopover();
                                usageRoot.controller.showCliToast("Running /compact…");
                            }
                        }
                    }
                }

                // Context progress bar
                Item {
                    id: ctxBarWrap
                    Layout.fillWidth: true
                    height: 6

                    Rectangle {
                        anchors.fill: parent
                        radius: 3
                        color: "#5c080810"
                    }

                    Rectangle {
                        height: parent.height
                        width: (usageRoot.ctxWindow > 0 && usageRoot.ctxUsed > 0)
                            ? Math.max(6, ctxBarWrap.width * (usageRoot.ctxPct / 100.0))
                            : 0
                        radius: 3

                        Behavior on width {
                            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                        }

                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop {
                                position: 0.0
                                color: usageRoot.ctxPct >= 88
                                    ? "#e8ab82"
                                    : (usageRoot.ctxPct >= 70 ? "#f0d494" : "#7da8f0")
                            }
                            GradientStop {
                                position: 1.0
                                color: usageRoot.ctxPct >= 88
                                    ? "#e68ba4"
                                    : (usageRoot.ctxPct >= 70 ? "#e8ab82" : "#89dceb")
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        Layout.fillWidth: true
                        text: usageRoot.session
                            ? (usageRoot.turnsCount + (usageRoot.turnsCount === 1 ? " turn" : " turns") + " · " + NovaDaemon.basenameOf(usageRoot.session.workspacePath || NovaDaemon.effectiveWorkspacePath))
                            : NovaDaemon.basenameOf(NovaDaemon.effectiveWorkspacePath)
                        color: "#7d86a4"
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }

                    Text {
                        visible: !!(NovaDaemon.agyUsage && NovaDaemon.agyUsage.updatedAt)
                        text: usageRoot.clockTick >= 0 ? usageRoot.formatUpdatedAt(NovaDaemon.agyUsage ? NovaDaemon.agyUsage.updatedAt : "") : ""
                        color: "#7d86a4"
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }
                }
            }
        }
    }
}
