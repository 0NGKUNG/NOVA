import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// Agents & Sessions -> Account & Quota sub-page (lazy-loaded).
ColumnLayout {
    id: sub

    signal toastRequested(string msg, bool isErr)
    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)
    signal refreshAdminRequested()
    signal refreshSessionsRequested()
    signal overviewUpdated(var nextOverview)

    property string providerId: "agy"
    property var providerObj: ({})
    property var overview: ({})
    property var sessions: []
    property bool _barReady: false

    Layout.fillWidth: true
    spacing: 24

    readonly property var quotaWindows: {
        const usage = AgyAuthUsageService.agyUsage;
        if (!usage || !usage.windows) return [];
        const raw = usage.windows;
        if (typeof raw.length === "number") {
            const out = [];
            for (let i = 0; i < raw.length; i++) {
                const w = raw[i];
                if (!w) continue;
                const pct = w.remainingPercent !== undefined
                    ? Number(w.remainingPercent)
                    : (w.remainingPct !== undefined
                        ? Number(w.remainingPct)
                        : (w.percent !== undefined ? Number(w.percent) : (w.usedPct !== undefined ? (100 - Number(w.usedPct)) : 0)));
                out.push({
                    label: String(w.label || w.name || w.id || "Quota"),
                    detail: String(w.resetLabel || w.resetsAt || w.window || ""),
                    pct: Math.max(0, Math.min(100, Math.round(isNaN(pct) ? 0 : pct)))
                });
            }
            return out;
        }
        const keys = Object.keys(raw);
        const mapped = [];
        for (let k = 0; k < keys.length; k++) {
            const key = keys[k];
            const w = raw[key];
            if (!w || typeof w !== "object") continue;
            const pct = w.remainingPercent !== undefined
                ? Number(w.remainingPercent)
                : (w.remainingPct !== undefined
                    ? Number(w.remainingPct)
                    : (w.percent !== undefined ? Number(w.percent) : 0));
            mapped.push({
                label: String(w.label || key),
                detail: String(w.resetLabel || w.resetsAt || ""),
                pct: Math.max(0, Math.min(100, Math.round(isNaN(pct) ? 0 : pct)))
            });
        }
        return mapped;
    }

    function resetWorkers() {
        DaemonClient.apiRequest("POST", "/api/agy/workers/reset", {}, () => {
            if (!sub) return;
            sub.toastRequested("Reset AGY workers", false);
            sub.refreshAdminRequested();
        }, err => {
            if (!sub) return;
            sub.toastRequested(err || "Reset failed", true);
        });
    }

    Component.onCompleted: Qt.callLater(() => sub._barReady = true)

    SettingsGroup {
        title: String((sub.providerObj && sub.providerObj.shortName) ? sub.providerObj.shortName : "AGY") + " Account"
        badgeText: AgyAuthUsageService.agyAccountEmail.length > 0 ? "Signed in" : "Signed out"
        badgeColor: AgyAuthUsageService.agyAccountEmail.length > 0 ? Theme.green : Theme.textFeedMuted

        headerRight: [
            SettingsButton {
                icon: "󰑓"
                variant: "ghost"
                compact: true
                onClicked: {
                    sub.refreshAdminRequested();
                    AgyAuthUsageService.refreshAgyAccount();
                    AgyAuthUsageService.refreshAgyUsage(false);
                }
            }
        ]

        SettingsRow {
            showDivider: false
            title: AgyAuthUsageService.agyAccountEmail.length > 0
                ? AgyAuthUsageService.agyAccountEmail
                : "Not signed in"
            subtitle: {
                if (AgyAuthUsageService.agyAuthError.length > 0) return AgyAuthUsageService.agyAuthError;
                if (AgyAuthUsageService.agyAuthStatus.length > 0) return AgyAuthUsageService.agyAuthStatus;
                const tier = sub.overview.accountTier ? String(sub.overview.accountTier) : "Standard";
                const ver = sub.overview.cliVersion ? (" · CLI v" + sub.overview.cliVersion) : "";
                return tier + ver;
            }

            Row {
                spacing: 8
                Layout.alignment: Qt.AlignVCenter

                SettingsButton {
                    visible: AgyAuthUsageService.agyAuthLoggingIn
                    text: "Cancel"
                    variant: "ghost"
                    compact: true
                    onClicked: AgyAuthUsageService.cancelAgyLogin()
                }

                SettingsButton {
                    visible: !AgyAuthUsageService.agyAuthLoggingIn && AgyAuthUsageService.agyAccountEmail.length === 0
                    text: "Sign in"
                    variant: "primary"
                    compact: true
                    onClicked: AgyAuthUsageService.startAgyLogin()
                }

                SettingsButton {
                    visible: !AgyAuthUsageService.agyAuthLoggingIn && AgyAuthUsageService.agyAccountEmail.length > 0
                    text: "Sign out"
                    variant: "subtle"
                    compact: true
                    onClicked: AgyAuthUsageService.logoutAgyAccount()
                }
            }
        }

        SettingsRow {
            title: "Reset Background Workers"
            subtitle: "Clears cached worker state if account or quota looks stale."

            SettingsButton {
                text: "Reset workers"
                variant: "subtle"
                compact: true
                onClicked: sub.resetWorkers()
            }
        }
    }

    SettingsGroup {
        title: "Usage Quotas"
        headerRight: [
            SettingsButton {
                text: AgyAuthUsageService.agyUsageLoading ? "Refreshing…" : "Refresh"
                variant: "subtle"
                compact: true
                enabled: !AgyAuthUsageService.agyUsageLoading
                onClicked: AgyAuthUsageService.refreshAgyUsage(true)
            }
        ]

        Rectangle {
            visible: sub.quotaWindows.length === 0
            Layout.fillWidth: true
            implicitHeight: 54
            color: "transparent"

            Text {
                anchors.centerIn: parent
                text: AgyAuthUsageService.agyUsageError.length > 0
                    ? AgyAuthUsageService.agyUsageError
                    : (AgyAuthUsageService.agyUsageLoading ? "Loading quota windows…" : "No quota data available yet.")
                color: Theme.textFeedMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }
        }

        Repeater {
            model: sub.quotaWindows

            delegate: SettingsRow {
                required property var modelData
                required property int index
                showDivider: index > 0
                title: modelData.label
                subtitle: modelData.detail

                RowLayout {
                    spacing: 12

                    Rectangle {
                        Layout.preferredWidth: 164
                        Layout.preferredHeight: 6
                        radius: 3
                        color: Theme.alpha(Theme.textPrimary, 0.14)

                        Rectangle {
                            height: parent.height
                            radius: 3
                            width: parent.width * (modelData.pct / 100)
                            color: modelData.pct <= 15
                                ? Theme.red
                                : (modelData.pct <= 35 ? Theme.peach : Theme.textPrimary)
                            Behavior on width {
                                enabled: sub._barReady
                                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 74
                        implicitHeight: 26
                        radius: 6
                        color: Theme.alpha(Theme.textPrimary, 0.07)

                        Text {
                            anchors.centerIn: parent
                            text: modelData.pct + "%"
                            color: Theme.textPrimary
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }
        }
    }

    SettingsGroup {
        title: "Related Settings"

        SettingsNavRow {
            showDivider: false
            icon: "󰚩"
            title: "Models & Policies"
            subtitle: "Default model, permission preset, telemetry, and hooks"
            onClicked: sub.selectSubTab("models")
        }

        SettingsNavRow {
            icon: "󰌆"
            title: "API & Providers"
            subtitle: "Gemini failover pool and optional chat provider keys"
            onClicked: sub.navigateRequested("api", "")
        }
    }
}
