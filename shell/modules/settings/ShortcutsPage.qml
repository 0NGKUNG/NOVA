import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Shortcuts page: editable Hyprland & NOVA keybind manager with live capture, conflict check, and Lua validation.
SettingsPageShell {
    id: page

    signal navigateRequested(string pageId, string subId)

    property string searchQuery: ""
    property string categoryFilter: "All"

    // Inline rebind state
    property int editingLine: -1
    property string editOldRawKey: ""
    property string editTitle: ""
    property var editMods: []
    property string editKey: ""
    property bool recordingKey: false

    // Add custom shortcut drawer state
    property bool showAddDrawer: false
    property string addLabel: ""
    property string addCmd: ""
    property var addMods: ["SUPER"]
    property string addKey: ""
    property bool recordingAddKey: false

    readonly property bool editingShortcut: page.editingLine > 0 || page.showAddDrawer
    readonly property var modChoices: ["SUPER", "CTRL", "SHIFT", "ALT"]

    readonly property var filteredBinds: {
        const q = String(page.searchQuery || "").trim().toLowerCase();
        const cat = String(page.categoryFilter || "All");
        const src = page.asList(SettingsDiagService.shortcuts);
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
                    + page.asList(b.keys).join(" ")
                ).toLowerCase();
                if (hay.indexOf(q) === -1) continue;
            }
            out.push(b);
        }
        return out;
    }

    function hasMod(list, mod) {
        const arr = page.asList(list);
        return arr.indexOf(mod) !== -1;
    }

    function toggleMod(list, mod) {
        const arr = page.asList(list);
        const next = [];
        let removed = false;
        for (let i = 0; i < arr.length; i++) {
            if (arr[i] === mod) {
                removed = true;
            } else {
                next.push(arr[i]);
            }
        }
        if (!removed) next.push(mod);
        return page.modChoices.filter(m => next.indexOf(m) !== -1);
    }

    function buildCombo(mods, key) {
        const cleanKey = String(key || "").trim();
        if (!cleanKey) return "";
        const arr = page.asList(mods).filter(m => page.modChoices.indexOf(m) !== -1);
        return arr.concat([cleanKey]).join("+");
    }

    function normalizeComboKey(combo) {
        return String(combo || "").toUpperCase().split("+").map(s => s.trim()).filter(Boolean).sort().join("+");
    }

    function findConflict(combo, excludeLineNo) {
        const target = page.normalizeComboKey(combo);
        if (!target) return "";
        const src = page.asList(SettingsDiagService.shortcuts);
        for (let i = 0; i < src.length; i++) {
            const b = src[i];
            if (!b) continue;
            if (excludeLineNo > 0 && Number(b.lineNo || 0) === excludeLineNo) continue;
            const other = page.normalizeComboKey(page.asList(b.keys).join("+"));
            if (other && other === target) return String(b.title || "another shortcut");
        }
        return "";
    }

    function qtKeyToHyprName(event) {
        const k = event.key;
        if (k === Qt.Key_Super_L || k === Qt.Key_Super_R || k === Qt.Key_Meta
            || k === Qt.Key_Control || k === Qt.Key_Shift || k === Qt.Key_Alt || k === Qt.Key_AltGr) {
            return "";
        }
        if (k >= Qt.Key_A && k <= Qt.Key_Z) return String.fromCharCode(k);
        if (k >= Qt.Key_0 && k <= Qt.Key_9) return String.fromCharCode(k);
        if (k >= Qt.Key_F1 && k <= Qt.Key_F12) return "F" + (k - Qt.Key_F1 + 1);
        const map = {};
        map[Qt.Key_Space] = "Space";
        map[Qt.Key_Return] = "Return";
        map[Qt.Key_Enter] = "Return";
        map[Qt.Key_Tab] = "Tab";
        map[Qt.Key_Backtab] = "Tab";
        map[Qt.Key_Backspace] = "BackSpace";
        map[Qt.Key_Delete] = "Delete";
        map[Qt.Key_Print] = "Print";
        map[Qt.Key_Left] = "left";
        map[Qt.Key_Right] = "right";
        map[Qt.Key_Up] = "up";
        map[Qt.Key_Down] = "down";
        map[Qt.Key_Home] = "Home";
        map[Qt.Key_End] = "End";
        map[Qt.Key_PageUp] = "Page_Up";
        map[Qt.Key_PageDown] = "Page_Down";
        map[Qt.Key_Backslash] = "backslash";
        map[Qt.Key_Slash] = "slash";
        map[Qt.Key_Minus] = "minus";
        map[Qt.Key_Equal] = "equal";
        map[Qt.Key_BracketLeft] = "bracketleft";
        map[Qt.Key_BracketRight] = "bracketright";
        map[Qt.Key_Semicolon] = "semicolon";
        map[Qt.Key_Apostrophe] = "apostrophe";
        map[Qt.Key_Comma] = "comma";
        map[Qt.Key_Period] = "period";
        map[Qt.Key_QuoteLeft] = "grave";
        if (map[k]) return map[k];
        return "";
    }

    function openEdit(bindData) {
        const ln = Number(bindData.lineNo || 0);
        if (!bindData.editable || ln <= 0) return;
        if (page.editingLine === ln) {
            page.cancelEdit();
            return;
        }
        page.showAddDrawer = false;
        page.recordingAddKey = false;
        page.editingLine = ln;
        page.editOldRawKey = String(bindData.rawKey || "");
        page.editTitle = String(bindData.title || "");
        const tokens = page.asList(bindData.keys);
        const mods = [];
        let key = "";
        for (let i = 0; i < tokens.length; i++) {
            const up = String(tokens[i] || "").toUpperCase();
            if (page.modChoices.indexOf(up) !== -1) {
                if (mods.indexOf(up) === -1) mods.push(up);
            } else {
                key = String(tokens[i] || "");
            }
        }
        page.editMods = page.modChoices.filter(m => mods.indexOf(m) !== -1);
        page.editKey = key;
        page.recordingKey = false;
    }

    function cancelEdit() {
        page.editingLine = -1;
        page.editOldRawKey = "";
        page.editTitle = "";
        page.editMods = [];
        page.editKey = "";
        page.recordingKey = false;
    }

    function openAddDrawer() {
        page.cancelEdit();
        page.showAddDrawer = !page.showAddDrawer;
        page.recordingAddKey = false;
        if (page.showAddDrawer) {
            page.addLabel = "";
            page.addCmd = "";
            page.addMods = ["SUPER"];
            page.addKey = "";
        }
    }

    function saveRebind() {
        const combo = page.buildCombo(page.editMods, page.editKey);
        if (!combo || page.editingLine <= 0) {
            page.showToast("Pick a key combination first", true);
            return;
        }
        SettingsDiagService.rebindShortcut(page.editingLine, page.editOldRawKey, combo);
    }

    function saveAdd() {
        const combo = page.buildCombo(page.addMods, page.addKey);
        if (!page.addLabel.trim()) {
            page.showToast("Enter a shortcut label", true);
            return;
        }
        if (!page.addCmd.trim()) {
            page.showToast("Enter a command to execute", true);
            return;
        }
        if (!combo) {
            page.showToast("Pick a key combination", true);
            return;
        }
        SettingsDiagService.addShortcut(page.addLabel.trim(), combo, page.addCmd.trim());
    }

    Connections {
        target: SettingsDiagService
        function onActionToast(ok, msg) {
            page.showToast(msg, !ok);
            if (ok) {
                page.cancelEdit();
                page.showAddDrawer = false;
                page.recordingAddKey = false;
            }
        }
    }

    Shortcut {
        sequence: "Escape"
        context: Qt.WindowShortcut
        enabled: page.editingShortcut
        onActivated: {
            if (page.recordingKey) page.recordingKey = false;
            else if (page.recordingAddKey) page.recordingAddKey = false;
            else if (page.editingLine > 0) page.cancelEdit();
            else if (page.showAddDrawer) page.showAddDrawer = false;
        }
    }

    Component.onCompleted: SettingsDiagService.refreshShortcuts()

    // Reusable borderless modifier toggle pill
    component ModPill: Rectangle {
        id: mp
        property string label: ""
        property bool active: false
        signal toggled()

        implicitWidth: mpTxt.implicitWidth + 16
        implicitHeight: 26
        radius: 6
        color: mp.active
            ? Theme.textPrimary
            : (mpMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.12) : Theme.alpha(Theme.textPrimary, 0.06))

        Behavior on color { ColorAnimation { duration: 100 } }

        Text {
            id: mpTxt
            anchors.centerIn: parent
            text: mp.label
            color: mp.active ? Theme.textOnAccent : Theme.textSubtext0
            font.family: Theme.fontMono
            font.pixelSize: 10
            font.weight: Font.Bold
        }

        MouseArea {
            id: mpMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: mp.toggled()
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
        subtitle: PowerDisplayService.hyprConfigMode === "lua"
            ? "Click any keybind to rebind it live. Changes validate with luac -p, back up hyprland.lua, and reload Hyprland."
            : "Click any keybind to rebind it live. Changes back up hyprland.conf and reload Hyprland."

        headerRight: [
            SettingsButton {
                text: page.showAddDrawer ? "Close" : "Add Shortcut"
                icon: page.showAddDrawer ? "" : "󰐕"
                variant: page.showAddDrawer ? "subtle" : "primary"
                compact: true
                onClicked: page.openAddDrawer()
            },
            SettingsButton {
                icon: "󰑓"
                variant: "ghost"
                compact: true
                onClicked: SettingsDiagService.refreshShortcuts()
            }
        ]

        // Collapsible Add Custom Shortcut drawer (flush borderless inside group)
        Rectangle {
            id: addDrawer
            visible: page.showAddDrawer
            Layout.fillWidth: true
            implicitHeight: addCol.implicitHeight + 30
            color: Theme.alpha(Theme.textPrimary, 0.03)

            readonly property string pendingCombo: page.buildCombo(page.addMods, page.addKey)
            readonly property string conflictTitle: page.findConflict(pendingCombo, -1)

            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                height: 1
                color: Theme.hairline
            }

            ColumnLayout {
                id: addCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 16
                spacing: 12

                Text {
                    text: "NEW CUSTOM SHORTCUT"
                    color: Theme.textFeedMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    font.letterSpacing: 0.8
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        Layout.preferredWidth: 210
                        Layout.preferredHeight: 34
                        radius: 8
                        color: addLabelIn.activeFocus ? Theme.alpha(Theme.textPrimary, 0.11) : Theme.alpha(Theme.textPrimary, 0.06)

                        TextInput {
                            id: addLabelIn
                            anchors.fill: parent
                            anchors.leftMargin: 11
                            anchors.rightMargin: 11
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            selectByMouse: true
                            clip: true
                            text: page.addLabel
                            onTextChanged: page.addLabel = text

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: addLabelIn.text.length === 0
                                text: "Label (e.g. Open Browser)"
                                color: Theme.textFeedMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        radius: 8
                        color: addCmdIn.activeFocus ? Theme.alpha(Theme.textPrimary, 0.11) : Theme.alpha(Theme.textPrimary, 0.06)

                        TextInput {
                            id: addCmdIn
                            anchors.fill: parent
                            anchors.leftMargin: 11
                            anchors.rightMargin: 11
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.textPrimary
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            selectByMouse: true
                            clip: true
                            text: page.addCmd
                            onTextChanged: page.addCmd = text

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: addCmdIn.text.length === 0
                                text: "Command (e.g. chromium)"
                                color: Theme.textFeedMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Repeater {
                        model: page.modChoices
                        delegate: ModPill {
                            required property string modelData
                            label: modelData
                            active: page.hasMod(page.addMods, modelData)
                            onToggled: page.addMods = page.toggleMod(page.addMods, modelData)
                        }
                    }

                    Text {
                        text: "+"
                        color: Theme.textFeedMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }

                    // Click to record key, or type Hyprland key name
                    Rectangle {
                        id: addRecBox
                        Layout.preferredWidth: 140
                        Layout.preferredHeight: 28
                        radius: 6
                        color: page.recordingAddKey
                            ? Theme.alpha(Theme.textPrimary, 0.16)
                            : Theme.alpha(Theme.textPrimary, 0.07)
                        focus: page.recordingAddKey

                        Keys.onPressed: event => {
                            if (!page.recordingAddKey) return;
                            if (event.key === Qt.Key_Escape) {
                                page.recordingAddKey = false;
                                event.accepted = true;
                                return;
                            }
                            const name = page.qtKeyToHyprName(event);
                            if (name) {
                                page.addKey = name;
                                page.recordingAddKey = false;
                                event.accepted = true;
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: page.recordingAddKey
                            text: "Press a key…"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }

                        TextInput {
                            id: addKeyIn
                            visible: !page.recordingAddKey
                            anchors.fill: parent
                            anchors.leftMargin: 9
                            anchors.rightMargin: 9
                            horizontalAlignment: TextInput.AlignHCenter
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.textPrimary
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            selectByMouse: true
                            clip: true
                            text: page.addKey
                            onTextChanged: page.addKey = text

                            Text {
                                anchors.centerIn: parent
                                visible: addKeyIn.text.length === 0
                                text: "Key (e.g. B)"
                                color: Theme.textFeedMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }
                        }
                    }

                    SettingsButton {
                        text: page.recordingAddKey ? "Stop" : "Capture"
                        variant: page.recordingAddKey ? "primary" : "subtle"
                        compact: true
                        onClicked: {
                            page.recordingAddKey = !page.recordingAddKey;
                            if (page.recordingAddKey) addRecBox.forceActiveFocus();
                        }
                    }

                    Item { Layout.fillWidth: true }

                    SettingsButton {
                        text: "Cancel"
                        variant: "ghost"
                        compact: true
                        onClicked: {
                            page.showAddDrawer = false;
                            page.recordingAddKey = false;
                        }
                    }

                    SettingsButton {
                        text: SettingsDiagService.shortcutSaving ? "Saving…" : "Add & Apply"
                        variant: "primary"
                        compact: true
                        enabled: !SettingsDiagService.shortcutSaving
                        onClicked: page.saveAdd()
                    }
                }

                Text {
                    visible: addDrawer.conflictTitle.length > 0
                    text: "⚠ Already used by: " + addDrawer.conflictTitle
                    color: Theme.peach
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
            }
        }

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

            delegate: ColumnLayout {
                id: bindWrap
                required property var modelData
                required property int index
                readonly property var keysList: page.asList(modelData.keys)
                readonly property bool isEditable: !!modelData.editable && Number(modelData.lineNo || 0) > 0
                readonly property bool isEditing: bindWrap.isEditable && page.editingLine === Number(modelData.lineNo || 0)
                readonly property string conflictTitle: bindWrap.isEditing
                    ? page.findConflict(page.buildCombo(page.editMods, page.editKey), Number(modelData.lineNo || 0))
                    : ""

                Layout.fillWidth: true
                spacing: 0

                SettingsRow {
                    showDivider: bindWrap.index > 0
                    minHeight: 52
                    interactive: true
                    title: String(bindWrap.modelData.title || "")
                    subtitle: String(bindWrap.modelData.command || "")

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
                                text: String(bindWrap.modelData.category || "")
                                color: Theme.textSubtext0
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }
                        },
                        Rectangle {
                            visible: !!bindWrap.modelData.custom
                            implicitWidth: custTxt.implicitWidth + 12
                            implicitHeight: 18
                            radius: 9
                            color: Theme.alpha(Theme.green, 0.14)

                            Text {
                                id: custTxt
                                anchors.centerIn: parent
                                text: "Custom"
                                color: Theme.green
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                    ]

                    Row {
                        spacing: 6
                        Layout.alignment: Qt.AlignVCenter

                        // Clickable keycap cluster (opens inline rebind when editable)
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            implicitWidth: capsRow.implicitWidth + (bindWrap.isEditable ? 8 : 0)
                            implicitHeight: 28
                            radius: 6
                            color: (bindWrap.isEditable && (bindWrap.isEditing || capsMouse.containsMouse))
                                ? Theme.alpha(Theme.textPrimary, 0.08)
                                : "transparent"

                            Behavior on color { ColorAnimation { duration: 100 } }

                            Row {
                                id: capsRow
                                anchors.centerIn: parent
                                spacing: 5

                                Repeater {
                                    model: bindWrap.keysList

                                    delegate: Rectangle {
                                        required property string modelData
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
                            }

                            MouseArea {
                                id: capsMouse
                                anchors.fill: parent
                                hoverEnabled: bindWrap.isEditable
                                enabled: bindWrap.isEditable
                                cursorShape: bindWrap.isEditable ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: page.openEdit(bindWrap.modelData)
                            }
                        }

                        SettingsButton {
                            visible: bindWrap.isEditable
                            icon: bindWrap.isEditing ? "󰅖" : "󰏫"
                            variant: bindWrap.isEditing ? "subtle" : "ghost"
                            compact: true
                            onClicked: page.openEdit(bindWrap.modelData)
                        }

                        SettingsButton {
                            visible: !!bindWrap.modelData.custom
                            icon: "󰆴"
                            variant: "ghost"
                            compact: true
                            enabled: !SettingsDiagService.shortcutSaving
                            onClicked: SettingsDiagService.deleteShortcut(
                                Number(bindWrap.modelData.lineNo || 0),
                                String(bindWrap.modelData.rawKey || "")
                            )
                        }

                        SettingsButton {
                            icon: "󰆏"
                            variant: "ghost"
                            compact: true
                            onClicked: SettingsDiagService.copyText(bindWrap.modelData.rawRule || "")
                        }
                    }
                }

                // Inline rebind editor directly below the selected row
                Rectangle {
                    visible: bindWrap.isEditing
                    Layout.fillWidth: true
                    implicitHeight: editBar.implicitHeight + 22
                    color: Theme.alpha(Theme.textPrimary, 0.035)

                    ColumnLayout {
                        id: editBar
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: 16
                        anchors.rightMargin: 16
                        anchors.topMargin: 11
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Repeater {
                                model: page.modChoices
                                delegate: ModPill {
                                    required property string modelData
                                    label: modelData
                                    active: page.hasMod(page.editMods, modelData)
                                    onToggled: page.editMods = page.toggleMod(page.editMods, modelData)
                                }
                            }

                            Text {
                                text: "+"
                                color: Theme.textFeedMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }

                            Rectangle {
                                id: editRecBox
                                Layout.preferredWidth: 140
                                Layout.preferredHeight: 28
                                radius: 6
                                color: page.recordingKey
                                    ? Theme.alpha(Theme.textPrimary, 0.16)
                                    : Theme.alpha(Theme.textPrimary, 0.08)
                                focus: page.recordingKey

                                Keys.onPressed: event => {
                                    if (!page.recordingKey) return;
                                    if (event.key === Qt.Key_Escape) {
                                        page.recordingKey = false;
                                        event.accepted = true;
                                        return;
                                    }
                                    const name = page.qtKeyToHyprName(event);
                                    if (name) {
                                        page.editKey = name;
                                        page.recordingKey = false;
                                        event.accepted = true;
                                    }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: page.recordingKey
                                    text: "Press a key…"
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                }

                                TextInput {
                                    id: editKeyIn
                                    visible: !page.recordingKey
                                    anchors.fill: parent
                                    anchors.leftMargin: 9
                                    anchors.rightMargin: 9
                                    horizontalAlignment: TextInput.AlignHCenter
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: Theme.textPrimary
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    selectByMouse: true
                                    clip: true
                                    text: page.editKey
                                    onTextChanged: page.editKey = text
                                }
                            }

                            SettingsButton {
                                text: page.recordingKey ? "Stop" : "Capture"
                                variant: page.recordingKey ? "primary" : "subtle"
                                compact: true
                                onClicked: {
                                    page.recordingKey = !page.recordingKey;
                                    if (page.recordingKey) editRecBox.forceActiveFocus();
                                }
                            }

                            Item { Layout.fillWidth: true }

                            SettingsButton {
                                text: "Cancel"
                                variant: "ghost"
                                compact: true
                                onClicked: page.cancelEdit()
                            }

                            SettingsButton {
                                text: SettingsDiagService.shortcutSaving ? "Saving…" : "Save & Apply"
                                variant: "primary"
                                compact: true
                                enabled: !SettingsDiagService.shortcutSaving
                                onClicked: page.saveRebind()
                            }
                        }

                        Text {
                            visible: bindWrap.conflictTitle.length > 0
                            text: "⚠ Already used by: " + bindWrap.conflictTitle
                            color: Theme.peach
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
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
