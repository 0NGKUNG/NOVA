import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// System & Hardware -> Power sub-page (lazy-loaded).
ColumnLayout {
    id: sub

    signal toastRequested(string msg, bool isErr)
    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)

    property bool _barReady: false

    Layout.fillWidth: true
    spacing: 24

    Component.onCompleted: Qt.callLater(() => sub._barReady = true)

    SettingsGroup {
        title: "Battery & Efficiency"
        badgeText: PowerDisplayService.hasBattery
            ? (PowerDisplayService.batteryPercent + "%" + (PowerDisplayService.batteryCharging ? " · Charging" : (PowerDisplayService.batteryFull ? " · Full" : "")))
            : "AC Power"
        badgeColor: PowerDisplayService.batteryCritical
            ? Theme.red
            : (PowerDisplayService.batteryWarning
                ? Theme.peach
                : ((PowerDisplayService.batteryCharging || PowerDisplayService.batteryFull) ? Theme.green : Theme.textSecondary))

        SettingsRow {
            visible: PowerDisplayService.hasBattery
            showDivider: false
            title: "Battery Level"
            subtitle: PowerDisplayService.batteryCharging
                ? "Charging on AC power."
                : (PowerDisplayService.batteryFull ? "Fully charged." : "Running on battery.")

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
                        width: parent.width * Math.max(0, Math.min(1, PowerDisplayService.batteryPercent / 100))
                        color: PowerDisplayService.batteryCritical
                            ? Theme.red
                            : (PowerDisplayService.batteryWarning ? Theme.peach : Theme.textPrimary)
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
                        text: PowerDisplayService.batteryPercent + "%"
                        color: Theme.textPrimary
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                }
            }
        }

        SettingsRow {
            showDivider: PowerDisplayService.hasBattery
            title: "Power Saver Mode"
            subtitle: "Switches CPU power profile and drops internal display refresh rate to 48 Hz."

            SettingsToggle {
                checked: PowerDisplayService.powerSaverActive
                onToggled: PowerDisplayService.togglePowerSaver()
            }
        }

        SettingsRow {
            visible: PowerDisplayService.hasBattery && PowerDisplayService.chargeLimitBackend !== "none"
            showDivider: true
            title: "80% Battery Charge Limit"
            subtitle: PowerDisplayService.chargeLimitBackend === "sysfs"
                ? "Managed via Linux battery charge threshold (sysfs)."
                : (PowerDisplayService.chargeLimitAvailable
                    ? "Protects battery lifespan via hp-charge-limit-rs."
                    : "Managed by hp-charge-limit-rs (may require password if polkit prompts).")

            SettingsToggle {
                checked: PowerDisplayService.chargeLimitEnabled
                onToggled: PowerDisplayService.toggleChargeLimit()
            }
        }
    }

    SettingsGroup {
        title: "Idle & Sleep"

        SettingsRow {
            showDivider: false
            title: "Stay Awake"
            subtitle: "Inhibits automatic screen dim, lock, and sleep while enabled."

            SettingsToggle {
                checked: PowerDisplayService.stayAwakeEnabled
                onToggled: PowerDisplayService.toggleStayAwake()
            }
        }

        SettingsRow {
            title: "Idle Daemon (hypridle)"
            subtitle: PowerDisplayService.hypridleActive
                ? "Running — dims after 5 min, locks after 10 min."
                : "Stopped — automatic idle dim and lock are disabled."

            SettingsToggle {
                checked: PowerDisplayService.hypridleActive
                onToggled: PowerDisplayService.toggleHypridle()
            }
        }
    }

    SettingsGroup {
        title: "Related Settings"

        SettingsNavRow {
            showDivider: false
            icon: "󰍹"
            title: "Display"
            subtitle: "Refresh rate, brightness, Night Light, and monitor layout"
            onClicked: sub.selectSubTab("display")
        }

        SettingsNavRow {
            icon: "󰨇"
            title: "Diagnostics"
            subtitle: "Memory usage, PipeWire xruns, logs, and restarts"
            onClicked: sub.navigateRequested("diagnostics", "")
        }
    }
}
