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
    minimumSize: Qt.size(680, 540)
    title: "NOVA Settings"
    color: "transparent"
    visible: true

    property string searchQuery: ""
    property string activeSubTab: ""
    property bool sidebarCollapsed: false

    readonly property var subPageMeta: ({
        system: {
            display:   { label: "Display",   subtitle: "Monitors, resolution, refresh rate, scale, brightness, and Night Light" },
            sound:     { label: "Sound",     subtitle: "Default output & input devices, volume levels, and echo cancel" },
            network:   { label: "Network",   subtitle: "Wi-Fi networks, saved connections, and Ethernet status" },
            bluetooth: { label: "Bluetooth", subtitle: "Paired accessories, device battery, and discovery scan" },
            power:     { label: "Power",     subtitle: "Battery level, Power Saver, 80% charge limit, and idle controls" }
        },
        agents: {
            account:    { label: "Account & Quota",          subtitle: "AGY sign-in status, account tier, and usage quota windows" },
            models:     { label: "Models & Policies",        subtitle: "Default model, permission preset, telemetry, and hook groups" },
            extensions: { label: "Extensions, Skills & MCP", subtitle: "Toggle plugins, inspect MCP servers, and browse installed skills" },
            sessions:   { label: "Session History",          subtitle: "Search and clean up saved AGY CLI conversations" }
        }
    })

    readonly property var currentSubMeta: {
        const group = win.subPageMeta[IslandState.settingsPage];
        if (!group || !win.activeSubTab) return null;
        return group[win.activeSubTab] || null;
    }

    readonly property bool inSubPage: win.currentSubMeta !== null

    function navigateTo(pageId, subId) {
        const nextPage = String(pageId || "api");
        IslandState.settingsPage = nextPage;
        win.activeSubTab = (nextPage === "system" || nextPage === "agents") ? String(subId || "") : "";
    }

    readonly property var navItems: [
        { id: "api",         group: "NOVA",   icon: "󰌆", label: "API & Providers",   subtitle: "Gemini failover pool and optional chat provider keys", phase: "A" },
        { id: "voice",       group: "NOVA",   icon: "󰍬", label: "Voice & Vision",    subtitle: "Offline wake word, barge-in tuning, and Computer Use", phase: "A" },
        { id: "agents",      group: "NOVA",   icon: "󰚩", label: "Agents & Sessions", subtitle: "Models, effort, accounts, skills, and MCP servers",    phase: "C" },
        { id: "memory",      group: "NOVA",   icon: "󰋚", label: "Memory & Privacy",  subtitle: "Shared memory, history cleanup, and audit log",        phase: "C" },
        { id: "system",      group: "SYSTEM", icon: "󰒓", label: "System & Hardware", subtitle: "Monitors, audio routing, network, and power",          phase: "B" },
        { id: "shortcuts",   group: "SYSTEM", icon: "󰌌", label: "Shortcuts",         subtitle: "Searchable Hyprland and NOVA keybinds",                phase: "C" },
        { id: "diagnostics", group: "SYSTEM", icon: "󰨇", label: "Diagnostics",       subtitle: "Memory usage, PipeWire xruns, logs, and restarts",     phase: "C" }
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
        onActivated: {
            if (win.inSubPage) win.activeSubTab = "";
            else win.closeRequested();
        }
    }

    Shortcut {
        sequence: "Ctrl+K"
        context: Qt.WindowShortcut
        onActivated: {
            if (win.sidebarCollapsed) {
                win.sidebarCollapsed = false;
                Qt.callLater(() => searchInput.forceActiveFocus());
            } else {
                searchInput.forceActiveFocus();
            }
        }
    }

    Shortcut {
        sequence: "Ctrl+B"
        context: Qt.WindowShortcut
        onActivated: win.sidebarCollapsed = !win.sidebarCollapsed
    }

    component NavRow: Rectangle {
        id: navRow
        property var itemData: ({ id: "", icon: "", label: "" })
        readonly property bool selected: IslandState.settingsPage === itemData.id

        Layout.fillWidth: true
        implicitHeight: 36
        radius: 8
        color: navRow.selected
            ? Theme.alpha(Theme.textPrimary, 0.11)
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
            visible: !win.sidebarCollapsed
            anchors.fill: parent
            anchors.leftMargin: 13
            anchors.rightMargin: 10
            spacing: 10

            Text {
                text: navRow.itemData.icon
                color: navRow.selected
                    ? Theme.textPrimary
                    : (navMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0)
                font.family: Theme.fontIcon
                font.pixelSize: 15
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
        }

        // Compact icon-only content when sidebar is collapsed
        Item {
            visible: win.sidebarCollapsed
            anchors.fill: parent

            Text {
                anchors.centerIn: parent
                text: navRow.itemData.icon
                color: navRow.selected
                    ? Theme.textPrimary
                    : (navMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0)
                font.family: Theme.fontIcon
                font.pixelSize: 16
            }
        }

        MouseArea {
            id: navMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: win.navigateTo(navRow.itemData.id, "")
        }
    }

    Rectangle {
        id: shellFrame
        anchors.fill: parent
        radius: 14
        color: Theme.glassPanel
        clip: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Left Sidebar (236px expanded <-> 64px compact icon rail, Ctrl+B)
            Rectangle {
                Layout.preferredWidth: win.sidebarCollapsed ? 64 : 236
                Layout.fillHeight: true
                color: Theme.alpha(Theme.textPrimary, 0.035)
                clip: true

                Behavior on Layout.preferredWidth {
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: win.sidebarCollapsed ? 10 : 12
                    anchors.rightMargin: win.sidebarCollapsed ? 10 : 12
                    anchors.topMargin: 16
                    anchors.bottomMargin: 16
                    spacing: 14

                    // Brand header + Collapse toggle (expanded)
                    RowLayout {
                        visible: !win.sidebarCollapsed
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 28
                            Layout.preferredHeight: 28
                            radius: 8
                            color: Theme.alpha(Theme.textPrimary, 0.09)

                            Text {
                                anchors.centerIn: parent
                                text: "󰒓"
                                color: Theme.textPrimary
                                font.family: Theme.fontIcon
                                font.pixelSize: 15
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            text: "Settings"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 15
                            font.weight: Font.Bold
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            Layout.preferredWidth: 28
                            Layout.preferredHeight: 28
                            radius: 7
                            color: collapseMouse.containsMouse
                                ? Theme.alpha(Theme.textPrimary, 0.10)
                                : "transparent"

                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰍜"
                                color: collapseMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0
                                font.family: Theme.fontIcon
                                font.pixelSize: 15
                            }

                            MouseArea {
                                id: collapseMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: win.sidebarCollapsed = true
                            }
                        }
                    }

                    // Expand button (collapsed)
                    Rectangle {
                        visible: win.sidebarCollapsed
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 36
                        Layout.preferredHeight: 36
                        radius: 8
                        color: expandMouse.containsMouse
                            ? Theme.alpha(Theme.textPrimary, 0.11)
                            : Theme.alpha(Theme.textPrimary, 0.06)

                        Behavior on color { ColorAnimation { duration: 120 } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰍜"
                            color: expandMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0
                            font.family: Theme.fontIcon
                            font.pixelSize: 16
                        }

                        MouseArea {
                            id: expandMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.sidebarCollapsed = false
                        }
                    }

                    // Search button (collapsed -> expands and focuses input)
                    Rectangle {
                        visible: win.sidebarCollapsed
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 36
                        Layout.preferredHeight: 34
                        radius: 9
                        color: searchIconMouse.containsMouse
                            ? Theme.alpha(Theme.textPrimary, 0.11)
                            : Theme.alpha(Theme.textPrimary, 0.06)

                        Behavior on color { ColorAnimation { duration: 120 } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰍉"
                            color: searchIconMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0
                            font.family: Theme.fontIcon
                            font.pixelSize: 15
                        }

                        MouseArea {
                            id: searchIconMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                win.sidebarCollapsed = false;
                                Qt.callLater(() => searchInput.forceActiveFocus());
                            }
                        }
                    }

                    // Search field (Ctrl+K, expanded)
                    Rectangle {
                        visible: !win.sidebarCollapsed
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        radius: 9
                        color: searchInput.activeFocus
                            ? Theme.alpha(Theme.textPrimary, 0.11)
                            : Theme.alpha(Theme.textPrimary, 0.06)

                        Behavior on color { ColorAnimation { duration: 120 } }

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
                        id: navFlick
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
                                visible: !win.sidebarCollapsed && win.novaGroupItems.length > 0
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
                                visible: !win.sidebarCollapsed && win.systemGroupItems.length > 0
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

                            Rectangle {
                                visible: win.sidebarCollapsed && win.novaGroupItems.length > 0 && win.systemGroupItems.length > 0
                                Layout.alignment: Qt.AlignHCenter
                                Layout.topMargin: 8
                                Layout.bottomMargin: 8
                                Layout.preferredWidth: 24
                                Layout.preferredHeight: 1
                                color: Theme.hairline
                            }

                            Repeater {
                                model: win.systemGroupItems
                                delegate: NavRow {
                                    required property var modelData
                                    itemData: modelData
                                }
                            }

                            Text {
                                visible: !win.sidebarCollapsed && win.novaGroupItems.length === 0 && win.systemGroupItems.length === 0
                                Layout.alignment: Qt.AlignHCenter
                                Layout.topMargin: 24
                                text: "No matching settings"
                                color: Theme.textFeedMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }
                        }

                        SettingsScrollBar { flickable: navFlick }
                    }

                    // Sidebar Footer
                    RowLayout {
                        visible: !win.sidebarCollapsed
                        Layout.fillWidth: true
                        Layout.leftMargin: 6
                        Layout.rightMargin: 4
                        spacing: 6

                        Rectangle {
                            Layout.preferredWidth: 6
                            Layout.preferredHeight: 6
                            radius: 3
                            color: DaemonClient.connected ? Theme.green : Theme.yellow
                        }

                        Text {
                            text: "NOVA v0.5.1"
                            color: Theme.textSubtle
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: DaemonClient.connected ? "Online" : "Offline"
                            color: DaemonClient.connected ? Theme.textFeedMuted : Theme.yellow
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }
                    }

                    Rectangle {
                        visible: win.sidebarCollapsed
                        Layout.alignment: Qt.AlignHCenter
                        Layout.bottomMargin: 4
                        Layout.preferredWidth: 6
                        Layout.preferredHeight: 6
                        radius: 3
                        color: DaemonClient.connected ? Theme.green : Theme.yellow
                    }
                }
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
                        spacing: 16

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            // Breadcrumb title row (clickable parent when drilled into a System sub-page)
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: win.activeItem.label
                                    color: win.inSubPage
                                        ? (crumbHover.containsMouse ? Theme.textPrimary : Theme.textSubtle)
                                        : Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 20
                                    font.weight: Font.Bold

                                    MouseArea {
                                        id: crumbHover
                                        anchors.fill: parent
                                        enabled: win.inSubPage
                                        hoverEnabled: win.inSubPage
                                        cursorShape: win.inSubPage ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: win.activeSubTab = ""
                                    }
                                }

                                Text {
                                    visible: win.inSubPage
                                    text: "›"
                                    color: Theme.textFeedMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 18
                                    font.weight: Font.Normal
                                }

                                Text {
                                    visible: win.inSubPage
                                    text: win.inSubPage ? String(win.currentSubMeta.label || "") : ""
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 20
                                    font.weight: Font.Bold
                                }

                                Item { Layout.fillWidth: true }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: win.inSubPage
                                    ? String(win.currentSubMeta.subtitle || "")
                                    : win.activeItem.subtitle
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
                }

                // Active Page Loader with smooth fade-in transition
                Loader {
                    id: pageLoader
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    sourceComponent: {
                        if (IslandState.settingsPage === "voice") return voicePageComp;
                        if (IslandState.settingsPage === "agents") return agentsPageComp;
                        if (IslandState.settingsPage === "memory") return memoryPageComp;
                        if (IslandState.settingsPage === "system") return systemPageComp;
                        if (IslandState.settingsPage === "shortcuts") return shortcutsPageComp;
                        if (IslandState.settingsPage === "diagnostics") return diagnosticsPageComp;
                        return apiPageComp;
                    }

                    NumberAnimation {
                        id: pageFadeIn
                        target: pageLoader
                        property: "opacity"
                        from: 0.0
                        to: 1.0
                        duration: 140
                        easing.type: Easing.OutCubic
                    }

                    onLoaded: pageFadeIn.restart()
                }
            }
        }
    }

    Component {
        id: apiPageComp
        ApiProvidersPage {
            onNavigateRequested: (pageId, subId) => win.navigateTo(pageId, subId)
        }
    }

    Component {
        id: voicePageComp
        VoiceVisionPage {
            onNavigateRequested: (pageId, subId) => win.navigateTo(pageId, subId)
        }
    }

    Component {
        id: agentsPageComp
        AgentsSessionsPage {
            activeSubTab: win.activeSubTab
            onSelectSubTab: id => win.activeSubTab = id
            onNavigateRequested: (pageId, subId) => win.navigateTo(pageId, subId)
        }
    }

    Component {
        id: memoryPageComp
        MemoryPrivacyPage {
            onNavigateRequested: (pageId, subId) => win.navigateTo(pageId, subId)
        }
    }

    Component {
        id: systemPageComp
        SystemHardwarePage {
            activeSubTab: win.activeSubTab
            onSelectSubTab: id => win.activeSubTab = id
            onNavigateRequested: (pageId, subId) => win.navigateTo(pageId, subId)
        }
    }

    Component {
        id: shortcutsPageComp
        ShortcutsPage {
            onNavigateRequested: (pageId, subId) => win.navigateTo(pageId, subId)
        }
    }

    Component {
        id: diagnosticsPageComp
        DiagnosticsPage {
            onNavigateRequested: (pageId, subId) => win.navigateTo(pageId, subId)
        }
    }
}
