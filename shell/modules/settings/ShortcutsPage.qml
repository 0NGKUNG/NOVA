import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Shortcuts page (Phase C): searchable Hyprland & NOVA keybind cheat-sheet with keycap pills & copy.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    signal navigateRequested(string pageId, string subId)

    property string searchQuery: ""
    property string categoryFilter: "All"
    property string toastText: ""
    property bool toastError: false

    function _list(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    readonly property var filteredBinds: {
        const q = String(page.searchQuery || "").trim().toLowerCase();
        const cat = String(page.categoryFilter || "All");
        const src = page._list(SettingsDiagService.shortcuts);
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const b = src[i];
            if (!b) continue;
            if (cat !== "All" && String(b.category || "") !== cat) continue;
            if (q) {
                const hay = (
                    String(b.title || "") + " "
                    + String(b.command || "") + " "
                    + String(b.category || "") + " "
                    + page._list(b.keys).join(" ")
                ).toLowerCase();
                if (hay.indexOf(q) === -1) continue;
            }
            out.push(b);
        }
        return out;
    }

    Timer {
        id: toastTimer
        interval: 2200
        onTriggered: page.toastText = ""
    }

    function showToast(msg, isErr) {
        page.toastText = String(msg || "");
        page.toastError = !!isErr;
        if (page.toastText.length > 0) toastTimer.restart();
    }

    Connections {
        target: SettingsDiagService
        function onActionToast(ok, msg) {
            page.showToast(msg, !ok);
        }
    }

    Component.onCompleted: SettingsDiagService.refreshShortcuts()

    ColumnLayout {
        id: col
        width: Math.max(320, page.width - 64)
        x: 32
        y: 24
        spacing: 24

        // Toast banner
        Rectangle {
            visible: page.toastText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 38
            radius: 10
            color: page.toastError ? Theme.surfaceErrorBg : Theme.alpha(Theme.textPrimary, 0.09)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 8

                Text {
                    text: page.toastError ? "󰅙" : "󰄬"
                    color: page.toastError ? Theme.red : Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 14
                }

                Text {
                    Layout.fillWidth: true
                    text: page.toastText
                    color: page.toastError ? Theme.red : Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
            }
        }

        // Filter bar: Search + Category pills
        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 34
                radius: 8
                color: bindSearchIn.activeFocus
                    ? Theme.alpha(Theme.textPrimary, 0.11)
                    : Theme.alpha(Theme.textPrimary, 0.06)

                Behavior on color { ColorAnimation { duration: 120 } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 11
                    anchors.rightMargin: 10
                    spacing: 7

                    Text {
                        text: "󰍉"
                        color: bindSearchIn.activeFocus ? Theme.textPrimary : Theme.textFeedMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: 14
                    }

                    TextInput {
                        id: bindSearchIn
                        Layout.fillWidth: true
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        selectByMouse: true
                        selectionColor: Theme.selectionBg
                        selectedTextColor: Theme.textPrimary
                        clip: true
                        text: page.searchQuery
                        onTextChanged: page.searchQuery = text

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: bindSearchIn.text.length === 0
                            text: "Search keybinds or commands…"
                            color: Theme.textFeedMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                        }
                    }
                }
            }

            SettingsSegmented {
                compact: true
                currentValue: page.categoryFilter
                model: [
                    { id: "All",        label: "All" },
                    { id: "NOVA",       label: "NOVA" },
                    { id: "Windows",    label: "Windows" },
                    { id: "Workspaces", label: "Workspaces" },
                    { id: "Media",      label: "Media" },
                    { id: "System",     label: "System" }
                ]
                onSelected: id => page.categoryFilter = id
            }
        }

        // Active Keybindings group
        SettingsGroup {
            title: "Active Keybindings"
            badgeText: page.filteredBinds.length + " shown"
            badgeColor: Theme.textSecondary
            subtitle: "Parsed live from ~/.config/hypr/hyprland.lua plus built-in NOVA Settings hotkeys."

            headerRight: [
                SettingsButton {
                    icon: "󰑓"
                    variant: "ghost"
                    compact: true
                    onClicked: SettingsDiagService.refreshShortcuts()
                }
            ]

            Rectangle {
                visible: page.filteredBinds.length === 0
                Layout.fillWidth: true
                implicitHeight: 54
                color: "transparent"

                Text {
                    anchors.centerIn: parent
                    text: SettingsDiagService.shortcutsLoading ? "Loading keybindings…" : "No matching shortcuts found."
                    color: Theme.textFeedMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
            }

            Repeater {
                model: page.filteredBinds

                delegate: SettingsRow {
                    id: bindRow
                    required property var modelData
                    required property int index
                    readonly property var keysList: page._list(modelData.keys)

                    showDivider: bindRow.index > 0
                    minHeight: 52
                    interactive: true
                    title: String(modelData.title || "")
                    subtitle: String(modelData.command || "")

                    titleRight: [
                        Rectangle {
                            visible: page.categoryFilter === "All"
                            implicitWidth: catTxt.implicitWidth + 12
                            implicitHeight: 18
                            radius: 9
                            color: Theme.alpha(Theme.textPrimary, 0.08)

                            Text {
                                id: catTxt
                                anchors.centerIn: parent
                                text: String(bindRow.modelData.category || "")
                                color: Theme.textSubtext0
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }
                        }
                    ]

                    Row {
                        spacing: 6
                        Layout.alignment: Qt.AlignVCenter

                        Repeater {
                            model: bindRow.keysList

                            delegate: Rectangle {
                                required property string modelData
                                anchors.verticalCenter: parent.verticalCenter
                                implicitWidth: Math.max(24, capTxt.implicitWidth + 12)
                                implicitHeight: 24
                                radius: 6
                                color: Theme.alpha(Theme.textPrimary, 0.08)

                                Text {
                                    id: capTxt
                                    anchors.centerIn: parent
                                    text: modelData
                                    color: Theme.textPrimary
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }
                        }

                        SettingsButton {
                            icon: "󰆏"
                            variant: "ghost"
                            compact: true
                            onClicked: SettingsDiagService.copyText(bindRow.modelData.rawRule || "")
                        }
                    }
                }
            }
        }

        // Related Settings
        SettingsGroup {
            title: "Related Settings"

            SettingsNavRow {
                showDivider: false
                icon: "󰒓"
                title: "System & Hardware"
                subtitle: "Monitors, audio routing, network, Bluetooth, and power"
                onClicked: page.navigateRequested("system", "")
            }

            SettingsNavRow {
                icon: "󰨇"
                title: "Diagnostics"
                subtitle: "Memory usage, PipeWire xruns, logs, and restarts"
                onClicked: page.navigateRequested("diagnostics", "")
            }
        }
    }

    SettingsScrollBar { flickable: page }
}
