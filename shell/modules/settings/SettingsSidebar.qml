import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Left collapsible navigation & deep search sidebar for NovaSettingsWindow.
Rectangle {
    id: sidebar

    property bool collapsed: false
    property string searchQuery: ""
    property string appVersion: "NOVA v0.12.0"
    property var novaGroupItems: []
    property var systemGroupItems: []
    property var subPageMatches: []

    readonly property bool searchFocused: searchInput.activeFocus

    signal navigateRequested(string pageId, string subId)
    signal toggleCollapsedRequested(bool collapsed)
    signal searchQueryEdited(string query)

    function focusSearch() {
        if (sidebar.collapsed) {
            sidebar.toggleCollapsedRequested(false);
            Qt.callLater(() => searchInput.forceActiveFocus());
        } else {
            searchInput.forceActiveFocus();
        }
    }

    function clearSearch() {
        searchInput.text = "";
    }

    Layout.preferredWidth: sidebar.collapsed ? 64 : 236
    Layout.fillHeight: true
    color: Theme.alpha(Theme.textPrimary, 0.035)
    clip: true

    Behavior on Layout.preferredWidth {
        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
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
            visible: !sidebar.collapsed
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
            visible: sidebar.collapsed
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
            onClicked: sidebar.navigateRequested(navRow.itemData.id, "")
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: sidebar.collapsed ? 10 : 12
        anchors.rightMargin: sidebar.collapsed ? 10 : 12
        anchors.topMargin: 16
        anchors.bottomMargin: 16
        spacing: 14

        // Brand header + Collapse toggle (expanded)
        RowLayout {
            visible: !sidebar.collapsed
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
                    onClicked: sidebar.toggleCollapsedRequested(true)
                }
            }
        }

        // Expand button (collapsed)
        Rectangle {
            visible: sidebar.collapsed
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
                onClicked: sidebar.toggleCollapsedRequested(false)
            }
        }

        // Search button (collapsed -> expands and focuses input)
        Rectangle {
            visible: sidebar.collapsed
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
                onClicked: sidebar.focusSearch()
            }
        }

        // Search field (Ctrl+K, expanded)
        Rectangle {
            visible: !sidebar.collapsed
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
                    text: sidebar.searchQuery
                    onTextChanged: {
                        if (text !== sidebar.searchQuery) sidebar.searchQueryEdited(text);
                    }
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
                    visible: !sidebar.collapsed && sidebar.novaGroupItems.length > 0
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
                    model: sidebar.novaGroupItems
                    delegate: NavRow {
                        required property var modelData
                        itemData: modelData
                    }
                }

                Text {
                    visible: !sidebar.collapsed && sidebar.systemGroupItems.length > 0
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
                    visible: sidebar.collapsed && sidebar.novaGroupItems.length > 0 && sidebar.systemGroupItems.length > 0
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 8
                    Layout.bottomMargin: 8
                    Layout.preferredWidth: 24
                    Layout.preferredHeight: 1
                    color: Theme.hairline
                }

                Repeater {
                    model: sidebar.systemGroupItems
                    delegate: NavRow {
                        required property var modelData
                        itemData: modelData
                    }
                }

                // Direct deep-link sub-page results when searching
                Text {
                    visible: !sidebar.collapsed && sidebar.subPageMatches.length > 0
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
                    model: !sidebar.collapsed ? sidebar.subPageMatches : []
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
                                sidebar.navigateRequested(jumpRow.modelData.pageId, jumpRow.modelData.subId);
                                searchInput.text = "";
                            }
                        }
                    }
                }

                Text {
                    visible: !sidebar.collapsed && sidebar.novaGroupItems.length === 0 && sidebar.systemGroupItems.length === 0 && sidebar.subPageMatches.length === 0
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
            visible: !sidebar.collapsed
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
                text: sidebar.appVersion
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
            visible: sidebar.collapsed
            Layout.alignment: Qt.AlignHCenter
            Layout.bottomMargin: 4
            Layout.preferredWidth: 6
            Layout.preferredHeight: 6
            radius: 3
            color: DaemonClient.connected ? Theme.green : Theme.yellow
        }
    }
}
