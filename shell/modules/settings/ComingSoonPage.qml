import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Clean preview card for upcoming Phase B & C Settings pages with quick jump to Notch tabs.
Item {
    id: root

    property string pageId: ""
    property string pageIcon: "󰒓"
    property string pageLabel: ""
    property string pageSubtitle: ""
    property string pagePhase: "B"

    signal closeWindowRequested()

    readonly property string notchTargetTab: {
        if (root.pageId === "system") return "system";
        if (root.pageId === "agents") return "agents";
        if (root.pageId === "memory") return "chat";
        if (root.pageId === "diagnostics") return "apps";
        return "";
    }

    readonly property var plannedItems: {
        if (root.pageId === "system") return [
            "Display resolution, refresh rate, scale & projector presets",
            "Default speaker/mic picker & echo-cancel settings",
            "Wi-Fi networks, Bluetooth pairing & power/idle controls"
        ];
        if (root.pageId === "agents") return [
            "Default model, effort level & permission presets",
            "AGY / Codex / Claude accounts & quota monitors",
            "Skills, rules, MCP servers & future multi-agent sessions"
        ];
        if (root.pageId === "memory") return [
            "View, add, search & delete shared memory.md facts",
            "Chat & Live session history cleanup",
            "Full Computer Use audit trail"
        ];
        if (root.pageId === "shortcuts") return [
            "Searchable Hyprland keybind cheat-sheet",
            "NOVA Notch, Voice & Agent hotkeys",
            "One-click copy of keybind rules"
        ];
        if (root.pageId === "diagnostics") return [
            "nova-daemon & Quickshell RAM / uptime overview",
            "PipeWire quantum & audio xrun status",
            "Live logs, service restart buttons & config export"
        ];
        return [];
    }

    ColumnLayout {
        anchors.centerIn: parent
        width: Math.min(root.width - 56, 480)

        SettingsCard {
            RowLayout {
                Layout.fillWidth: true
                spacing: 14

                Rectangle {
                    width: 44
                    height: 44
                    radius: 12
                    color: Theme.alpha(Theme.accent, 0.16)
                    border.width: 1
                    border.color: Theme.alpha(Theme.accent, 0.28)

                    Text {
                        anchors.centerIn: parent
                        text: root.pageIcon
                        color: Theme.accent
                        font.family: Theme.fontIcon
                        font.pixelSize: 20
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    Text {
                        text: root.pageLabel
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 16
                        font.weight: Font.Bold
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.pageSubtitle
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        wrapMode: Text.Wrap
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: prevCol.implicitHeight + 24
                radius: 10
                color: Theme.surfaceInset
                border.width: 1
                border.color: Theme.alpha(Theme.textPrimary, 0.05)

                ColumnLayout {
                    id: prevCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 12
                    spacing: 8

                    Text {
                        text: "PLANNED IN PHASE " + root.pagePhase
                        color: Theme.textDim
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                        font.letterSpacing: 0.7
                    }

                    Repeater {
                        model: root.plannedItems
                        delegate: RowLayout {
                            required property string modelData
                            Layout.fillWidth: true
                            spacing: 8

                            Rectangle {
                                width: 5
                                height: 5
                                radius: 2.5
                                color: Theme.accent
                            }

                            Text {
                                Layout.fillWidth: true
                                text: modelData
                                color: Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                visible: root.notchTargetTab.length > 0

                Item { Layout.fillWidth: true }

                SettingsButton {
                    text: "Open in Notch (" + root.notchTargetTab + ")"
                    variant: "primary"
                    onClicked: {
                        root.closeWindowRequested();
                        IslandState.openMode(root.notchTargetTab);
                    }
                }
            }
        }
    }
}
