import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../config"
import "../../services"

// Standalone lazy-loaded NOVA Settings window (0 MB RAM when closed).
// Floats centered over active workspaces without disturbing tiled layouts.
FloatingWindow {
    id: win

    signal closeRequested()

    implicitWidth: 980
    implicitHeight: 640
    minimumSize: Qt.size(780, 520)
    title: "NOVA Settings"
    color: "transparent"
    visible: true

    property string searchQuery: ""

    readonly property var navItems: [
        { id: "api",         icon: "󰌆", label: "API & Providers",    subtitle: "Gemini failover pool & provider keys", phase: "A" },
        { id: "voice",       icon: "󰍬", label: "Voice & Vision",     subtitle: "Wake word, barge-in RMS & Computer Use", phase: "A" },
        { id: "system",      icon: "󰒓", label: "System & Hardware",  subtitle: "Monitors, audio, network & power", phase: "B" },
        { id: "agents",      icon: "󰚩", label: "Agents & Sessions",  subtitle: "Models, effort, accounts, skills & MCP", phase: "C" },
        { id: "memory",      icon: "󰋚", label: "Memory & Privacy",   subtitle: "Shared memory, history & audit log", phase: "C" },
        { id: "shortcuts",   icon: "󰌌", label: "Shortcuts",          subtitle: "Searchable Hyprland & NOVA keybinds", phase: "C" },
        { id: "diagnostics", icon: "󰨇", label: "Diagnostics",        subtitle: "RAM, PipeWire xruns, logs & restarts", phase: "C" }
    ]

    readonly property var filteredNav: {
        const q = String(win.searchQuery || "").trim().toLowerCase();
        if (!q) return win.navItems;
        const out = [];
        for (let i = 0; i < win.navItems.length; i++) {
            const it = win.navItems[i];
            if (it.label.toLowerCase().indexOf(q) !== -1
                || it.subtitle.toLowerCase().indexOf(q) !== -1
                || it.id.indexOf(q) !== -1) {
                out.push(it);
            }
        }
        return out;
    }

    readonly property var activeItem: {
        for (let i = 0; i < win.navItems.length; i++) {
            if (win.navItems[i].id === IslandState.settingsPage) return win.navItems[i];
        }
        return win.navItems[0];
    }

    onVisibleChanged: {
        if (!visible) win.closeRequested();
    }

    Shortcut {
        sequence: "Escape"
        context: Qt.WindowShortcut
        enabled: !searchInput.activeFocus
        onActivated: win.closeRequested()
    }

    Rectangle {
        id: shellFrame
        anchors.fill: parent
        radius: Theme.radiusLg
        color: Theme.glassPanel
        border.width: 1
        border.color: Theme.surfaceBorderSubtle
        clip: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Left Sidebar (228px)
            Rectangle {
                Layout.preferredWidth: 228
                Layout.fillHeight: true
                color: Theme.surfaceRecessed

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 12

                    // App title
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            width: 26
                            height: 26
                            radius: Theme.radiusSm
                            color: Theme.alpha(Theme.accent, 0.20)

                            Text {
                                anchors.centerIn: parent
                                text: "󰒓"
                                color: Theme.accent
                                font.family: Theme.fontIcon
                                font.pixelSize: 13
                            }
                        }

                        ColumnLayout {
                            spacing: 0
                            Text {
                                text: "NOVA Settings"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 13
                                font.weight: Font.Bold
                            }
                            Text {
                                text: "v0.5.1 · Desktop Hub"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                        }
                    }

                    // Sidebar search input
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 32
                        radius: Theme.radiusSm
                        color: Theme.surfaceInset
                        border.width: 1
                        border.color: searchInput.activeFocus ? Theme.alpha(Theme.accent, 0.55) : Theme.surfaceBorderSubtle

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 6

                            Text {
                                text: "󰍉"
                                color: Theme.textMuted
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }

                            TextInput {
                                id: searchInput
                                Layout.fillWidth: true
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                clip: true
                                text: win.searchQuery
                                onTextChanged: win.searchQuery = text
                                Keys.onEscapePressed: {
                                    if (text.length > 0) text = "";
                                    else searchInput.focus = false;
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: searchInput.text.length === 0
                                    text: "Find setting…"
                                    color: Theme.textDim
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }
                            }
                        }
                    }

                    // Nav items
                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 3
                        model: win.filteredNav

                        delegate: Rectangle {
                            id: navRow
                            required property var modelData
                            readonly property bool selected: IslandState.settingsPage === modelData.id

                            width: ListView.view.width
                            height: 36
                            radius: Theme.radiusSm
                            color: navRow.selected
                                ? Theme.alpha(Theme.accent, 0.18)
                                : (navMouse.containsMouse ? Theme.glassPillHover : "transparent")
                            Behavior on color { ColorAnimation { duration: 120 } }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 10

                                Text {
                                    text: navRow.modelData.icon
                                    color: navRow.selected ? Theme.accent : Theme.textSecondary
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 14
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: navRow.modelData.label
                                    color: navRow.selected ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                    font.weight: navRow.selected ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }

                                Text {
                                    visible: navRow.modelData.phase !== "A"
                                    text: navRow.modelData.phase
                                    color: Theme.textDim
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    font.weight: Font.DemiBold
                                }
                            }

                            MouseArea {
                                id: navMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: IslandState.settingsPage = navRow.modelData.id
                            }
                        }
                    }
                }
            }

            // Hairline divider
            Rectangle {
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                color: Theme.surfaceDivider
            }

            // Right Detail Pane
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                // Top bar
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 54
                    color: "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 24
                        anchors.rightMargin: 18
                        spacing: 12

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Text {
                                text: win.activeItem.label
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 16
                                font.weight: Font.Bold
                            }
                            Text {
                                text: win.activeItem.subtitle
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }

                        Rectangle {
                            width: 28
                            height: 28
                            radius: Theme.radiusSm
                            color: closeMouse.containsMouse ? Theme.alpha(Theme.red, 0.22) : Theme.surfaceCard

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: closeMouse.containsMouse ? Theme.red : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 16
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: closeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: win.closeRequested()
                            }
                        }
                    }

                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 1
                        color: Theme.surfaceDivider
                    }
                }

                // Active page Loader
                Loader {
                    id: pageLoader
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    sourceComponent: {
                        if (IslandState.settingsPage === "api") return apiPageComp;
                        if (IslandState.settingsPage === "voice") return voicePageComp;
                        return comingSoonComp;
                    }
                }
            }
        }
    }

    Component {
        id: apiPageComp
        ApiProvidersPage {}
    }

    Component {
        id: voicePageComp
        VoiceVisionPage {}
    }

    Component {
        id: comingSoonComp
        ComingSoonPage {
            pageId: win.activeItem.id
            pageLabel: win.activeItem.label
            pageSubtitle: win.activeItem.subtitle
            pagePhase: win.activeItem.phase
            onCloseWindowRequested: win.closeRequested()
        }
    }
}
