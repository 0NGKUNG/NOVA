import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Clean preview page for upcoming Phase B & C Settings sections with quick jump to Notch tabs.
Flickable {
    id: root

    property string pageId: ""
    property string pageIcon: "󰒓"
    property color pageTint: Theme.textSecondary
    property string pageLabel: ""
    property string pageSubtitle: ""
    property string pagePhase: "B"

    signal closeWindowRequested()

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    readonly property string notchTargetTab: {
        if (root.pageId === "system") return "system";
        if (root.pageId === "agents") return "agents";
        if (root.pageId === "memory") return "chat";
        if (root.pageId === "diagnostics") return "apps";
        return "";
    }

    readonly property var plannedItems: {
        if (root.pageId === "system") return [
            { title: "Displays & Monitors", detail: "Resolution, refresh rate, scale, layout, and projector presets." },
            { title: "Sound & Audio",       detail: "Default speaker/mic picker and echo-cancel routing." },
            { title: "Network & Power",     detail: "Wi-Fi networks, Bluetooth pairing, and idle controls." }
        ];
        if (root.pageId === "agents") return [
            { title: "Models & Policies",   detail: "Default model, effort level, and permission presets." },
            { title: "Accounts & Quotas",   detail: "AGY, Codex, and Claude accounts with usage monitoring." },
            { title: "Extensions & MCP",    detail: "Skills, rules, MCP servers, and multi-agent session history." }
        ];
        if (root.pageId === "memory") return [
            { title: "Shared Memory",       detail: "View, add, search, and delete memory.md entries." },
            { title: "History Cleanup",     detail: "Clear old Chat and Live Voice session records." },
            { title: "Audit Log",           detail: "Inspect the full Computer Use action trail." }
        ];
        if (root.pageId === "shortcuts") return [
            { title: "Hyprland Keybinds",   detail: "Searchable cheat-sheet of active compositor shortcuts." },
            { title: "NOVA Hotkeys",        detail: "Notch, Voice, Search, and Agent quick bindings." },
            { title: "Quick Copy",          detail: "One-click copy of keybind rules for reference." }
        ];
        if (root.pageId === "diagnostics") return [
            { title: "Resource Usage",      detail: "nova-daemon and Quickshell RAM, CPU, and uptime." },
            { title: "Audio Health",        detail: "PipeWire quantum and xrun status at a glance." },
            { title: "Logs & Restarts",     detail: "Live service logs, restart buttons, and config export." }
        ];
        return [];
    }

    ColumnLayout {
        id: col
        width: Math.max(320, Math.min(root.width - 64, 880))
        x: 32
        y: 24
        spacing: 24

        SettingsGroup {
            title: "Planned Roadmap"
            icon: root.pageIcon
            iconTint: root.pageTint
            badgeText: "Phase " + root.pagePhase
            badgeColor: root.pageTint
            subtitle: "These controls are scheduled next for this standalone Settings window."

            Repeater {
                model: root.plannedItems

                delegate: SettingsRow {
                    required property var modelData
                    required property int index
                    showDivider: index > 0
                    title: modelData.title
                    subtitle: modelData.detail
                }
            }

            Rectangle {
                visible: root.notchTargetTab.length > 0
                Layout.fillWidth: true
                implicitHeight: 54
                color: "transparent"

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    height: 1
                    color: Theme.hairline
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 12

                    Text {
                        Layout.fillWidth: true
                        text: "Basic controls are already available inside the NOVA Notch."
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }

                    SettingsButton {
                        text: "Open in Notch (" + root.notchTargetTab + ")"
                        variant: "primary"
                        compact: true
                        onClicked: {
                            root.closeWindowRequested();
                            IslandState.openMode(root.notchTargetTab);
                        }
                    }
                }
            }
        }
    }
}
