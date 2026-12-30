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
    property string appVersion: "NOVA v0.20.1"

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
        enabled: !sidebar.searchFocused && !(pageLoader.item && pageLoader.item.editingShortcut)
        onActivated: {
            if (win.inSubPage) win.activeSubTab = "";
            else win.closeRequested();
        }
    }

    Shortcut {
        sequence: "Ctrl+K"
        context: Qt.WindowShortcut
        onActivated: sidebar.focusSearch()
    }

    Shortcut {
        sequence: "Ctrl+B"
        context: Qt.WindowShortcut
        onActivated: win.sidebarCollapsed = !win.sidebarCollapsed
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
            SettingsSidebar {
                id: sidebar
                collapsed: win.sidebarCollapsed
                searchQuery: win.searchQuery
                appVersion: win.appVersion
                novaGroupItems: win.novaGroupItems
                systemGroupItems: win.systemGroupItems
                subPageMatches: win.subPageMatches
                onNavigateRequested: (pageId, subId) => win.navigateTo(pageId, subId)
                onToggleCollapsedRequested: c => { win.sidebarCollapsed = c; }
                onSearchQueryEdited: q => { win.searchQuery = q; }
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
                    onStatusChanged: {
                        if (status === Loader.Error) {
                            FaultGuard.reportFault("settings:" + win.activePage.id, "Settings page failed to load: " + win.activePage.source, "isolated_page");
                        } else if (status === Loader.Ready) {
                            FaultGuard.markHealthy("settings:" + win.activePage.id);
                        }
                    }
                }

                Text {
                    visible: pageLoader.status === Loader.Error
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: "This settings page failed to load (logged to errors.jsonl)."
                    color: Theme.red
                    font.family: Theme.fontUI
                    font.pixelSize: 13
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
