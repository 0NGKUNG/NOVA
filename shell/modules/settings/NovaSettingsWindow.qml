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

    implicitWidth: 1020
    implicitHeight: 660
    minimumSize: Qt.size(820, 540)
    title: "NOVA Settings"
    color: "transparent"
    visible: true

    property string searchQuery: ""

    readonly property var navItems: [
        { id: "api",         group: "NOVA",   icon: "󰌆", label: "API & Providers",   subtitle: "Gemini failover pool & provider keys", phase: "A" },
        { id: "voice",       group: "NOVA",   icon: "󰍬", label: "Voice & Vision",    subtitle: "Wake word, barge-in RMS & Computer Use", phase: "A" },
        { id: "agents",      group: "NOVA",   icon: "󰚩", label: "Agents & Sessions", subtitle: "Models, effort, accounts, skills & MCP", phase: "C" },
        { id: "memory",      group: "NOVA",   icon: "󰋚", label: "Memory & Privacy",  subtitle: "Shared memory, history & audit log", phase: "C" },
        { id: "system",      group: "SYSTEM", icon: "󰒓", label: "System & Hardware", subtitle: "Monitors, audio, network & power", phase: "B" },
        { id: "shortcuts",   group: "SYSTEM", icon: "󰌌", label: "Shortcuts",         subtitle: "Searchable Hyprland & NOVA keybinds", phase: "C" },
        { id: "diagnostics", group: "SYSTEM", icon: "󰨇", label: "Diagnostics",       subtitle: "RAM, PipeWire xruns, logs & restarts", phase: "C" }
    ]

    function filteredForGroup(grp) {
        const q = String(win.searchQuery || "").trim().toLowerCase();
        const out = [];
        for (let i = 0; i < win.navItems.length; i++) {
            const it = win.navItems[i];
            if (it.group !== grp) continue;
            if (!q
                || it.label.toLowerCase().indexOf(q) !== -1
                || it.subtitle.toLowerCase().indexOf(q) !== -1
                || it.id.indexOf(q) !== -1) {
                out.push(it);
            }
        }
        return out;
    }

    readonly property var novaGroupItems: win.filteredForGroup("NOVA")
    readonly property var systemGroupItems: win.filteredForGroup("SYSTEM")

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

    component NavRow: Rectangle {
        id: navRow
        property var itemData: ({ id: "", icon: "", label: "" })
        readonly property bool selected: IslandState.settingsPage === itemData.id

        Layout.fillWidth: true
        implicitHeight: 36
        radius: 9
        color: navRow.selected
            ? Theme.alpha(Theme.accent, 0.14)
            : (navMouse.containsMouse ? Theme.glassPillHover : "transparent")
        Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

        // Left rounded accent pill on active item
        Rectangle {
            visible: navRow.selected
            width: 3
            height: 18
            radius: 1.5
            color: Theme.accent
            anchors.left: parent.left
            anchors.leftMargin: 4
            anchors.verticalCenter: parent.verticalCenter
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 13
            anchors.rightMargin: 10
            spacing: 10

            Text {
                text: navRow.itemData.icon
                color: navRow.selected
                    ? Theme.accent
                    : (navMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary)
                font.family: Theme.fontIcon
                font.pixelSize: 14
            }

            Text {
                Layout.fillWidth: true
                text: navRow.itemData.label
                color: navRow.selected ? Theme.textPrimary : Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: navRow.selected ? Font.DemiBold : Font.Normal
                elide: Text.ElideRight
            }

            // Live cyan wake-word indicator dot on Voice & Vision
            Rectangle {
                visible: navRow.itemData.id === "voice" && VoiceService.wakeWordEnabled
                width: 6
                height: 6
                radius: 3
                color: Theme.cyan
            }
        }

        MouseArea {
            id: navMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: IslandState.settingsPage = navRow.itemData.id
        }
    }

    Rectangle {
        id: shellFrame
        anchors.fill: parent
        radius: 16
        color: Theme.glassPanel
        border.width: 1
        border.color: Theme.alpha(Theme.textPrimary, 0.08)
        clip: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Left Sidebar (244px)
            Rectangle {
                Layout.preferredWidth: 244
                Layout.fillHeight: true
                color: Theme.surfaceRecessed

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    anchors.topMargin: 18
                    anchors.bottomMargin: 14
                    spacing: 14

                    // App Brand Header
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 2
                        spacing: 10

                        Rectangle {
                            width: 30
                            height: 30
                            radius: 9
                            color: Theme.alpha(Theme.accent, 0.18)
                            border.width: 1
                            border.color: Theme.alpha(Theme.accent, 0.30)

                            Text {
                                anchors.centerIn: parent
                                text: "󰒓"
                                color: Theme.accent
                                font.family: Theme.fontIcon
                                font.pixelSize: 15
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Text {
                                text: "NOVA Settings"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 14
                                font.weight: Font.Bold
                            }

                            RowLayout {
                                spacing: 5
                                Rectangle {
                                    width: 6
                                    height: 6
                                    radius: 3
                                    color: DaemonClient.connected ? Theme.green : Theme.yellow
                                }
                                Text {
                                    text: DaemonClient.connected ? "Connected" : "Local"
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                }
                            }
                        }
                    }

                    // Pill Search Box
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        radius: 10
                        color: Theme.surfaceInset
                        border.width: 1
                        border.color: searchInput.activeFocus
                            ? Theme.alpha(Theme.accent, 0.55)
                            : Theme.alpha(Theme.textPrimary, 0.06)
                        Behavior on border.color { ColorAnimation { duration: 120 } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 11
                            anchors.rightMargin: 8
                            spacing: 7

                            Text {
                                text: "󰍉"
                                color: searchInput.activeFocus ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontIcon
                                font.pixelSize: 13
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
                                    text: "Search settings…"
                                    color: Theme.textDim
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }
                            }

                            Rectangle {
                                visible: searchInput.text.length > 0
                                width: 18
                                height: 18
                                radius: 9
                                color: clearSearchMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceChip

                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: Theme.textSecondary
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: clearSearchMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: searchInput.text = ""
                                }
                            }
                        }
                    }

                    // Grouped Navigation
                    Flickable {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        contentWidth: width
                        contentHeight: navCol.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: navCol
                            width: parent.width
                            spacing: 4

                            Text {
                                visible: win.novaGroupItems.length > 0
                                Layout.leftMargin: 10
                                Layout.topMargin: 2
                                Layout.bottomMargin: 2
                                text: "NOVA"
                                color: Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                font.letterSpacing: 0.8
                            }

                            Repeater {
                                model: win.novaGroupItems
                                delegate: NavRow {
                                    required property var modelData
                                    itemData: modelData
                                }
                            }

                            Text {
                                visible: win.systemGroupItems.length > 0
                                Layout.leftMargin: 10
                                Layout.topMargin: 14
                                Layout.bottomMargin: 2
                                text: "SYSTEM"
                                color: Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                font.letterSpacing: 0.8
                            }

                            Repeater {
                                model: win.systemGroupItems
                                delegate: NavRow {
                                    required property var modelData
                                    itemData: modelData
                                }
                            }

                            Text {
                                visible: win.novaGroupItems.length === 0 && win.systemGroupItems.length === 0
                                Layout.alignment: Qt.AlignHCenter
                                Layout.topMargin: 24
                                text: "No matching settings"
                                color: Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }
                    }

                    // Sidebar Footer
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.hairline
                    }

                    Text {
                        Layout.leftMargin: 6
                        text: "NOVA v0.5.1 · Hyprland"
                        color: Theme.textDim
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }
                }
            }

            // Hairline vertical divider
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

                // Open 68px Page Header
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 68
                    color: "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 28
                        anchors.rightMargin: 22
                        spacing: 14

                        Rectangle {
                            width: 34
                            height: 34
                            radius: 10
                            color: Theme.surfaceCard
                            border.width: 1
                            border.color: Theme.alpha(Theme.textPrimary, 0.06)

                            Text {
                                anchors.centerIn: parent
                                text: win.activeItem.icon
                                color: Theme.accent
                                font.family: Theme.fontIcon
                                font.pixelSize: 16
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                text: win.activeItem.label
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 18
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
                            width: 30
                            height: 30
                            radius: 15
                            color: closeMouse.containsMouse ? Theme.alpha(Theme.red, 0.22) : Theme.surfaceChip
                            border.width: 1
                            border.color: closeMouse.containsMouse ? Theme.alpha(Theme.red, 0.35) : Theme.alpha(Theme.textPrimary, 0.06)
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: closeMouse.containsMouse ? Theme.red : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 17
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
                        color: Theme.hairline
                    }
                }

                // Active Page Loader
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
            pageIcon: win.activeItem.icon
            pageLabel: win.activeItem.label
            pageSubtitle: win.activeItem.subtitle
            pagePhase: win.activeItem.phase
            onCloseWindowRequested: win.closeRequested()
        }
    }
}
