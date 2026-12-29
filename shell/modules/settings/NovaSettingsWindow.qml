import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../config"
import "../../services"

// Standalone lazy-loaded NOVA Settings window (0 MB RAM when closed).
// Clean two-plane layout with distinct sidebar, hairline divider, and aligned detail pane.
FloatingWindow {
    id: win

    signal closeRequested()

    implicitWidth: 1020
    implicitHeight: 680
    minimumSize: Qt.size(840, 560)
    title: "NOVA Settings"
    color: "transparent"
    visible: true

    property string searchQuery: ""

    readonly property var navItems: [
        { id: "api",         group: "NOVA",   icon: "󰌆", tint: Theme.yellow,   label: "API & Providers",   subtitle: "Gemini failover pool and optional chat provider keys", phase: "A" },
        { id: "voice",       group: "NOVA",   icon: "󰍬", tint: Theme.cyan,     label: "Voice & Vision",    subtitle: "Offline wake word, barge-in tuning, and Computer Use", phase: "A" },
        { id: "agents",      group: "NOVA",   icon: "󰚩", tint: Theme.mauve,    label: "Agents & Sessions", subtitle: "Models, effort, accounts, skills, and MCP servers",    phase: "C" },
        { id: "memory",      group: "NOVA",   icon: "󰋚", tint: Theme.teal,     label: "Memory & Privacy",  subtitle: "Shared memory, history cleanup, and audit log",        phase: "C" },
        { id: "system",      group: "SYSTEM", icon: "󰒓", tint: Theme.lavender, label: "System & Hardware", subtitle: "Monitors, audio routing, network, and power",          phase: "B" },
        { id: "shortcuts",   group: "SYSTEM", icon: "󰌌", tint: Theme.peach,    label: "Shortcuts",         subtitle: "Searchable Hyprland and NOVA keybinds",                phase: "C" },
        { id: "diagnostics", group: "SYSTEM", icon: "󰨇", tint: Theme.green,    label: "Diagnostics",       subtitle: "Memory usage, PipeWire xruns, logs, and restarts",     phase: "C" }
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

    Shortcut {
        sequence: "Ctrl+K"
        context: Qt.WindowShortcut
        onActivated: searchInput.forceActiveFocus()
    }

    component NavRow: Rectangle {
        id: navRow
        property var itemData: ({ id: "", icon: "", label: "", tint: Theme.textSecondary })
        readonly property bool selected: IslandState.settingsPage === itemData.id
        readonly property color itemTint: itemData.tint || Theme.textSecondary

        Layout.fillWidth: true
        implicitHeight: 38
        radius: 8
        border.width: navRow.selected ? 1 : 0
        border.color: Theme.alpha(Theme.textPrimary, 0.10)
        color: navRow.selected
            ? Theme.alpha(Theme.textPrimary, 0.10)
            : (navMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.05) : "transparent")

        Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

        // Crisp 3x16 left white pill on active item
        Rectangle {
            visible: navRow.selected
            width: 3
            height: 16
            radius: 1.5
            color: Theme.textPrimary
            anchors.left: parent.left
            anchors.leftMargin: 4
            anchors.verticalCenter: parent.verticalCenter
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 11
            anchors.rightMargin: 10
            spacing: 10

            // Sleek tinted icon badge (System-tab palette)
            Rectangle {
                width: 24
                height: 24
                radius: 7
                color: navRow.selected
                    ? Theme.alpha(navRow.itemTint, 0.24)
                    : Theme.alpha(navRow.itemTint, 0.11)

                Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

                Text {
                    anchors.centerIn: parent
                    text: navRow.itemData.icon
                    color: navRow.selected ? Theme.textPrimary : navRow.itemTint
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }
            }

            Text {
                Layout.fillWidth: true
                text: navRow.itemData.label
                color: navRow.selected
                    ? Theme.textPrimary
                    : (navMouse.containsMouse ? Theme.textSecondary : Theme.textSubtext0)
                font.family: Theme.fontUI
                font.pixelSize: 13
                font.weight: navRow.selected ? Font.DemiBold : Font.Normal
                elide: Text.ElideRight
            }

            // Live green indicator dot when offline wake word is active
            Rectangle {
                visible: navRow.itemData.id === "voice" && VoiceService.wakeWordEnabled
                width: 6
                height: 6
                radius: 3
                color: Theme.green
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
        radius: 14
        color: Theme.glassPanel
        border.width: 1
        border.color: Theme.alpha(Theme.textPrimary, 0.10)
        clip: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Left Sidebar (236px, visibly elevated from canvas)
            Rectangle {
                Layout.preferredWidth: 236
                Layout.fillHeight: true
                color: Theme.alpha(Theme.textPrimary, 0.028)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    anchors.topMargin: 16
                    anchors.bottomMargin: 16
                    spacing: 14

                    // Brand header
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        spacing: 10

                        Rectangle {
                            width: 28
                            height: 28
                            radius: 8
                            color: Theme.alpha(Theme.textPrimary, 0.09)
                            border.width: 1
                            border.color: Theme.alpha(Theme.textPrimary, 0.14)

                            Text {
                                anchors.centerIn: parent
                                text: "󰒓"
                                color: Theme.textPrimary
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
                                    text: DaemonClient.connected ? "Daemon connected" : "Local mode"
                                    color: Theme.textFeedMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                }
                            }
                        }
                    }

                    // Search field (Ctrl+K)
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        radius: 9
                        color: Theme.alpha(Theme.textPrimary, 0.055)
                        border.width: 1
                        border.color: searchInput.activeFocus
                            ? Theme.alpha(Theme.textPrimary, 0.36)
                            : Theme.alpha(Theme.textPrimary, 0.08)

                        Behavior on border.color { ColorAnimation { duration: 120 } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 7

                            Text {
                                text: "󰍉"
                                color: searchInput.activeFocus ? Theme.textPrimary : Theme.textFeedMuted
                                font.family: Theme.fontIcon
                                font.pixelSize: 14
                            }

                            TextInput {
                                id: searchInput
                                Layout.fillWidth: true
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                selectByMouse: true
                                selectionColor: Theme.selectionBg
                                selectedTextColor: Theme.textPrimary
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
                                    color: Theme.textFeedMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }
                            }

                            Rectangle {
                                visible: searchInput.text.length === 0 && !searchInput.activeFocus
                                implicitWidth: kbdTxt.implicitWidth + 10
                                implicitHeight: 19
                                radius: 5
                                color: Theme.alpha(Theme.textPrimary, 0.07)

                                Text {
                                    id: kbdTxt
                                    anchors.centerIn: parent
                                    text: "^K"
                                    color: Theme.textFeedMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }
                            }

                            Rectangle {
                                visible: searchInput.text.length > 0
                                width: 18
                                height: 18
                                radius: 9
                                color: clearSearchMouse.containsMouse
                                    ? Theme.alpha(Theme.textPrimary, 0.14)
                                    : Theme.alpha(Theme.textPrimary, 0.08)

                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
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
                            spacing: 3

                            Text {
                                visible: win.novaGroupItems.length > 0
                                Layout.leftMargin: 10
                                Layout.topMargin: 2
                                Layout.bottomMargin: 4
                                text: "NOVA"
                                color: Theme.textFeedMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                font.letterSpacing: 0.9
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
                                Layout.topMargin: 16
                                Layout.bottomMargin: 4
                                text: "SYSTEM"
                                color: Theme.textFeedMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                font.letterSpacing: 0.9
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
                                color: Theme.textFeedMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 12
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
                        Layout.leftMargin: 8
                        text: "NOVA v0.5.1 · Hyprland"
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                }
            }

            // Hairline vertical divider
            Rectangle {
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                color: Theme.hairline
            }

            // Right Detail Pane
            ColumnLayout {
                id: rightPane
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                // Sticky 74px page header pinned left (clears center Notch pill & dead space)
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 74
                    color: "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 32
                        anchors.rightMargin: 24
                        spacing: 14

                        Rectangle {
                            width: 36
                            height: 36
                            radius: 10
                            color: Theme.alpha(win.activeItem.tint, 0.15)
                            border.width: 1
                            border.color: Theme.alpha(win.activeItem.tint, 0.24)

                            Text {
                                anchors.centerIn: parent
                                text: win.activeItem.icon
                                color: win.activeItem.tint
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
                                font.pixelSize: 20
                                font.weight: Font.Bold
                            }

                            Text {
                                Layout.fillWidth: true
                                text: win.activeItem.subtitle
                                color: Theme.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }

                        // Subtle borderless hover-only close button
                        Rectangle {
                            width: 28
                            height: 28
                            radius: 14
                            color: closeMouse.containsMouse
                                ? Theme.alpha(Theme.textPrimary, 0.08)
                                : "transparent"

                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: closeMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0
                                font.family: Theme.fontUI
                                font.pixelSize: 18
                                font.weight: Font.Normal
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
            pageTint: win.activeItem.tint
            pageLabel: win.activeItem.label
            pageSubtitle: win.activeItem.subtitle
            pagePhase: win.activeItem.phase
            onCloseWindowRequested: win.closeRequested()
        }
    }
}
