import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../config"
import "../../services"
import "SettingsRegistry.js" as Registry

// Standalone lazy-loaded NOVA Settings window (0 MB RAM when closed).
// Registry-driven navigation, deep sub-page search, collapsible sidebar, and single dynamic Loader.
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

    readonly property var activePage: Registry.findPage(IslandState.settingsPage)
    readonly property var currentSubMeta: Registry.findSubPage(IslandState.settingsPage, win.activeSubTab)
    readonly property bool inSubPage: win.currentSubMeta !== null
    readonly property var novaGroupItems: Registry.filterGroup("NOVA", win.searchQuery)
    readonly property var systemGroupItems: Registry.filterGroup("SYSTEM", win.searchQuery)
    readonly property var subPageMatches: Registry.searchSubPages(win.searchQuery)

    function navigateTo(pageId, subId) {
        const nextPage = Registry.findPage(pageId);
        IslandState.settingsPage = nextPage.id;
        win.activeSubTab = (nextPage.subPages && nextPage.subPages.length > 0) ? String(subId || "") : "";
    }

    Component.onCompleted: win.navigateTo(IslandState.settingsPage, IslandState.settingsSubPage)

    Connections {
        target: IslandState
        function onSettingsNavSerialChanged() {
            win.navigateTo(IslandState.settingsPage, IslandState.settingsSubPage);
        }
    }

    onVisibleChanged: {
        if (!visible) win.closeRequested();
    }

    Shortcut {
        sequence: "Escape"
        context: Qt.WindowShortcut
        enabled: !searchInput.activeFocus && !(pageLoader.item && pageLoader.item.editingShortcut)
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

                    // Grouped Navigation + Deep Sub-Page Jump Results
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

                            // Direct deep-link sub-page results when searching
                            Text {
                                visible: !win.sidebarCollapsed && win.subPageMatches.length > 0
                                Layout.leftMargin: 10
                                Layout.topMargin: 16
                                Layout.bottomMargin: 4
                                text: "JUMP TO"
                                color: Theme.textFeedMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                font.letterSpacing: 0.9
                            }

                            Repeater {
                                model: !win.sidebarCollapsed ? win.subPageMatches : []
                                delegate: Rectangle {
                                    id: jumpRow
                                    required property var modelData
                                    Layout.fillWidth: true
                                    implicitHeight: 42
                                    radius: 8
                                    color: jumpMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.06) : "transparent"

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 13
                                        anchors.rightMargin: 10
                                        spacing: 10

                                        Text {
                                            text: String(jumpRow.modelData.icon || "")
                                            color: jumpMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 13
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                Layout.fillWidth: true
                                                text: String(jumpRow.modelData.label || "")
                                                color: Theme.textPrimary
                                                font.family: Theme.fontUI
                                                font.pixelSize: 12
                                                font.weight: Font.Medium
                                                elide: Text.ElideRight
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                text: String(jumpRow.modelData.parentLabel || "")
                                                color: Theme.textFeedMuted
                                                font.family: Theme.fontUI
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: jumpMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            win.navigateTo(jumpRow.modelData.pageId, jumpRow.modelData.subId);
                                            searchInput.text = "";
                                        }
                                    }
                                }
                            }

                            Text {
                                visible: !win.sidebarCollapsed && win.novaGroupItems.length === 0 && win.systemGroupItems.length === 0 && win.subPageMatches.length === 0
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
                            text: "NOVA v0.11.0"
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

                // Sticky 74px page header with clickable breadcrumb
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

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: win.activePage.label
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
                                    : win.activePage.subtitle
                                color: Theme.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }

                        // Subtle borderless hover-only close button
                        Rectangle {
                            Layout.preferredWidth: 28
                            Layout.preferredHeight: 28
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

                // Single dynamic Loader driven by SettingsRegistry.js
                Loader {
                    id: pageLoader
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    source: Qt.resolvedUrl(win.activePage.source)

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

                Binding {
                    target: pageLoader.item
                    property: "activeSubTab"
                    value: win.activeSubTab
                    when: !!(pageLoader.item && win.activePage && win.activePage.subPages && win.activePage.subPages.length > 0)
                }

                Connections {
                    target: pageLoader.item
                    ignoreUnknownSignals: true
                    function onSelectSubTab(id) {
                        win.activeSubTab = String(id || "");
                    }
                    function onNavigateRequested(pageId, subId) {
                        win.navigateTo(pageId, subId);
                    }
                }
            }
        }
    }
}
