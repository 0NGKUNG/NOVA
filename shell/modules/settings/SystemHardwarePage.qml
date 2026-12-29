import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// System & Hardware page (Phase B): Display, Sound, Network, Bluetooth, and Power controls.
// Borderless full-width layout matching NOVA's dark glass + crisp white aesthetic.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)

    property string activeSubTab: ""
    property bool _barReady: false
    property var monitorDrafts: ({})
    property string toastText: ""
    property bool toastError: false

    // Wi-Fi inline password prompt state
    property string wifiPskSsid: ""
    property string wifiPskReason: ""
    property string wifiPskText: ""
    property bool showWifiPsk: false

    Timer {
        id: toastTimer
        interval: 2800
        onTriggered: page.toastText = ""
    }

    function showToast(msg, isErr) {
        page.toastText = String(msg || "");
        page.toastError = !!isErr;
        if (page.toastText.length > 0) toastTimer.restart();
    }

    function _syncRadioPanels() {
        const netOn = page.activeSubTab === "network";
        const btOn = page.activeSubTab === "bluetooth";
        NetworkService.wifiPanelOpen = netOn;
        if (!netOn) NetworkService.setWifiScanning(false);
        BluetoothService.btPanelOpen = btOn;
        if (!btOn) BluetoothService.setBtDiscovering(false);
    }

    function refreshAll() {
        PowerDisplayService.refreshDisplays();
        PowerDisplayService.refreshMonitorsFileStatus();
        PowerDisplayService.refreshBrightness();
        PowerDisplayService.refreshNightLight();
        PowerDisplayService.refreshPowerSaver();
        PowerDisplayService.refreshChargeLimit();
        PowerDisplayService.refreshAutoRotate();
        PowerDisplayService.refreshHypridle();
        AudioService.refreshAudioSinks();
        AudioService.refreshAudioSources();
    }

    // ---- Monitor draft helpers ----
    function _modesOf(m) {
        const raw = (m && m.availableModes) ? m.availableModes : null;
        if (!raw || raw.length === undefined || raw.length === 0) return [];
        const out = [];
        for (let i = 0; i < raw.length; i++) out.push(raw[i]);
        return out;
    }

    function _defaultDraftFor(m) {
        const mode = (m.width > 0 && m.height > 0)
            ? (m.width + "x" + m.height + "@" + Number(m.refreshRate || 60).toFixed(2))
            : "preferred";
        const matched = _matchAvailableMode(m, mode);
        return {
            mode: matched,
            scale: Math.round(Number(m.scale || 1) * 100) / 100,
            transform: Math.round(Number(m.transform || 0)),
            position: (Number(m.x || 0) === 0 && Number(m.y || 0) === 0) ? "0x0" : (m.x + "x" + m.y),
            disabled: !!m.disabled
        };
    }

    function _matchAvailableMode(m, fallback) {
        const modes = page._modesOf(m);
        for (let i = 0; i < modes.length; i++) {
            if (modes[i].w === m.width && modes[i].h === m.height && Math.abs(modes[i].hz - m.refreshRate) <= 1) {
                return modes[i].mode;
            }
        }
        return fallback;
    }

    function draftFor(m) {
        if (!m || !m.name) return ({ mode: "preferred", scale: 1, transform: 0, position: "auto", disabled: false });
        const d = page.monitorDrafts[m.name];
        return d ? d : page._defaultDraftFor(m);
    }

    function updateDraft(m, patch) {
        if (!m || !m.name) return;
        const next = Object.assign({}, page.monitorDrafts);
        next[m.name] = Object.assign({}, page.draftFor(m), patch);
        page.monitorDrafts = next;
    }

    function isDraftDirty(m) {
        const live = page._defaultDraftFor(m);
        const cur = page.draftFor(m);
        return cur.mode !== live.mode
            || Math.abs(Number(cur.scale) - Number(live.scale)) > 0.01
            || Number(cur.transform) !== Number(live.transform)
            || String(cur.position) !== String(live.position)
            || !!cur.disabled !== !!live.disabled;
    }

    function applyMonitorDraft(m) {
        const cur = page.draftFor(m);
        PowerDisplayService.applyMonitorConfig(m.name, cur.mode, cur.position, cur.scale, cur.transform, cur.disabled);
        page.showToast("Applied settings to " + m.name, false);
    }

    function _scaleChoices(curScale) {
        const std = [1, 1.25, 1.5, 1.75, 2];
        const out = [];
        for (let i = 0; i < std.length; i++) {
            const v = std[i];
            out.push({ id: String(v), label: (v === Math.round(v) ? (v + ".0") : String(v)) + "×" });
        }
        return out;
    }

    function _nearestScaleId(raw) {
        const std = [1, 1.25, 1.5, 1.75, 2];
        let best = 1;
        let diff = 999;
        const n = Number(raw || 1);
        for (let i = 0; i < std.length; i++) {
            const d = Math.abs(n - std[i]);
            if (d < diff) {
                diff = d;
                best = std[i];
            }
        }
        return String(best);
    }

    NumberAnimation {
        id: subTabFade
        target: col
        property: "opacity"
        from: 0.0
        to: 1.0
        duration: 130
        easing.type: Easing.OutCubic
    }

    onActiveSubTabChanged: {
        page.contentY = 0;
        page._syncRadioPanels();
        subTabFade.restart();
    }

    Component.onCompleted: {
        page.refreshAll();
        page._syncRadioPanels();
        Qt.callLater(() => page._barReady = true);
    }

    Component.onDestruction: {
        NetworkService.wifiPanelOpen = false;
        NetworkService.setWifiScanning(false);
        BluetoothService.btPanelOpen = false;
        BluetoothService.setBtDiscovering(false);
    }

    Connections {
        target: PowerDisplayService
        function onMonitorLayoutSaved(ok, msg) {
            page.showToast(msg, !ok);
        }
        function onDisplaysChanged() {
            const next = {};
            const list = PowerDisplayService.displays || [];
            for (let i = 0; i < list.length; i++) {
                const m = list[i];
                if (m && m.name && page.monitorDrafts[m.name] && page.isDraftDirty(m)) {
                    next[m.name] = page.monitorDrafts[m.name];
                }
            }
            page.monitorDrafts = next;
        }
    }

    Connections {
        target: NetworkService
        function onWifiNeedsPassword(ssid, reason) {
            page.wifiPskSsid = String(ssid || "");
            page.wifiPskReason = String(reason || "Password required");
            page.wifiPskText = "";
            page.showWifiPsk = false;
        }
    }

    ColumnLayout {
        id: col
        width: Math.max(320, page.width - 64)
        x: 32
        y: 24
        spacing: 24

        // Toast pill banner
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

        // ============================================================
        // HUB OVERVIEW (Windows 11-style entry screen)
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === ""
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Hardware & System"

                SettingsNavRow {
                    showDivider: false
                    icon: "󰍹"
                    title: "Display"
                    subtitle: "Monitors, resolution, refresh rate, scale, brightness, and Night Light"
                    statusText: {
                        const list = PowerDisplayService.displays || [];
                        if (list.length > 0 && list[0]) {
                            return list[0].width + "×" + list[0].height + " · " + list[0].refreshRate + " Hz";
                        }
                        return PowerDisplayService.brightnessPercent + "%";
                    }
                    onClicked: page.selectSubTab("display")
                }

                SettingsNavRow {
                    icon: "󰕾"
                    title: "Sound"
                    subtitle: "Default speaker, microphone, volume levels, and echo cancel"
                    statusText: AudioService.audioMuted
                        ? "Muted"
                        : (AudioService.defaultSinkShortName + " · " + AudioService.volumePercent + "%")
                    statusColor: AudioService.audioMuted ? Theme.red : Theme.textSubtle
                    onClicked: page.selectSubTab("sound")
                }

                SettingsNavRow {
                    icon: NetworkService.networkIcon
                    iconColor: NetworkService.networkConnected ? Theme.green : Theme.textSubtext0
                    title: "Network"
                    subtitle: "Wi-Fi networks, saved connections, and Ethernet status"
                    statusText: NetworkService.isWired
                        ? "Ethernet"
                        : (NetworkService.wifiSsid.length > 0
                            ? NetworkService.wifiSsid
                            : (NetworkService.wifiEnabled ? "Disconnected" : "Off"))
                    statusColor: NetworkService.networkConnected ? Theme.green : Theme.textSubtle
                    onClicked: page.selectSubTab("network")
                }

                SettingsNavRow {
                    icon: BluetoothService.btEnabled ? "󰂯" : "󰂲"
                    iconColor: BluetoothService.btConnectedCount > 0 ? Theme.green : Theme.textSubtext0
                    title: "Bluetooth"
                    subtitle: "Paired accessories, device battery, and discovery scan"
                    statusText: !BluetoothService.btEnabled
                        ? "Off"
                        : (BluetoothService.btConnectedCount > 0
                            ? (BluetoothService.btConnectedCount + " connected")
                            : "On")
                    statusColor: BluetoothService.btConnectedCount > 0 ? Theme.green : Theme.textSubtle
                    onClicked: page.selectSubTab("bluetooth")
                }

                SettingsNavRow {
                    icon: PowerDisplayService.batteryIcon
                    iconColor: PowerDisplayService.batteryCritical
                        ? Theme.red
                        : (PowerDisplayService.batteryWarning ? Theme.peach : (PowerDisplayService.batteryCharging ? Theme.green : Theme.textSubtext0))
                    title: "Power"
                    subtitle: "Battery level, Power Saver, 80% charge limit, and idle daemon"
                    statusText: PowerDisplayService.hasBattery
                        ? (PowerDisplayService.batteryPercent + "%" + (PowerDisplayService.batteryCharging ? " · Charging" : ""))
                        : "AC Power"
                    statusColor: PowerDisplayService.batteryCritical
                        ? Theme.red
                        : (PowerDisplayService.batteryWarning ? Theme.peach : (PowerDisplayService.batteryCharging ? Theme.green : Theme.textSubtle))
                    onClicked: page.selectSubTab("power")
                }
            }

            SettingsGroup {
                title: "Related Settings"

                SettingsNavRow {
                    showDivider: false
                    icon: "󰍬"
                    title: "Voice & Vision"
                    subtitle: "Offline wake word, barge-in RMS, and Computer Use"
                    onClicked: page.navigateRequested("voice", "")
                }

                SettingsNavRow {
                    icon: "󰌌"
                    title: "Shortcuts"
                    subtitle: "Searchable Hyprland and NOVA keybinds"
                    onClicked: page.navigateRequested("shortcuts", "")
                }
            }
        }

        // ============================================================
        // SUB-TAB 1: DISPLAY
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === "display"
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Displays & Monitors"
                badgeText: PowerDisplayService.displays.length + (PowerDisplayService.displays.length === 1 ? " display" : " displays")
                badgeColor: Theme.textSecondary
                subtitle: "Apply changes live via Hyprland. Saving writes to ~/.config/hypr/monitors.lua without touching hyprland.lua."

                headerRight: [
                    SettingsButton {
                        icon: "󰑓"
                        variant: "ghost"
                        compact: true
                        onClicked: {
                            PowerDisplayService.refreshDisplays();
                            PowerDisplayService.refreshMonitorsFileStatus();
                        }
                    },
                    SettingsButton {
                        visible: PowerDisplayService.savedMonitorLayoutExists
                        text: "Reset saved"
                        variant: "ghost"
                        compact: true
                        onClicked: PowerDisplayService.resetMonitorLayout()
                    },
                    SettingsButton {
                        text: "Save layout"
                        variant: "primary"
                        compact: true
                        onClicked: PowerDisplayService.saveMonitorLayout()
                    }
                ]

                // Cast Mode row
                SettingsRow {
                    showDivider: false
                    title: "Multi-Display Cast"
                    subtitle: PowerDisplayService.hasExternalMonitor
                        ? ("External display detected: " + PowerDisplayService.externalMonitorName)
                        : "Connect an external monitor or projector to switch cast modes."

                    SettingsSegmented {
                        compact: true
                        opacity: PowerDisplayService.hasExternalMonitor ? 1.0 : 0.45
                        currentValue: PowerDisplayService.displayCastMode
                        model: [
                            { id: "laptop",   label: "Laptop" },
                            { id: "extend",   label: "Extend" },
                            { id: "mirror",   label: "Mirror" },
                            { id: "external", label: "External" }
                        ]
                        onSelected: id => {
                            if (!PowerDisplayService.hasExternalMonitor && id !== "laptop") {
                                page.showToast("No external monitor connected", true);
                                return;
                            }
                            PowerDisplayService.setDisplayCastMode(id);
                            page.showToast("Switched display mode to " + id, false);
                        }
                    }
                }

                // Per-monitor controls
                Repeater {
                    model: PowerDisplayService.displays

                    delegate: ColumnLayout {
                        id: monWrap
                        required property var modelData
                        required property int index
                        readonly property var draft: page.draftFor(monWrap.modelData)
                        readonly property bool dirty: page.isDraftDirty(monWrap.modelData)
                        readonly property var modes: page._modesOf(monWrap.modelData)
                        readonly property bool canToggleDisable: PowerDisplayService.displays.length > 1

                        Layout.fillWidth: true
                        spacing: 0

                        // Monitor summary + Apply row
                        SettingsRow {
                            showDivider: true
                            title: String(monWrap.modelData.name || "Display")
                            subtitle: {
                                const desc = monWrap.modelData.description ? (monWrap.modelData.description + " · ") : "";
                                if (monWrap.modelData.disabled) return desc + "Disabled";
                                return desc + monWrap.modelData.width + "×" + monWrap.modelData.height
                                    + " @ " + monWrap.modelData.refreshRate + " Hz · "
                                    + monWrap.modelData.scale + "× · pos " + monWrap.modelData.x + "x" + monWrap.modelData.y;
                            }

                            titleRight: [
                                Rectangle {
                                    implicitWidth: monStTxt.implicitWidth + 12
                                    implicitHeight: 18
                                    radius: 9
                                    color: monWrap.modelData.disabled
                                        ? Theme.alpha(Theme.textPrimary, 0.07)
                                        : Theme.alpha(Theme.green, 0.16)

                                    Text {
                                        id: monStTxt
                                        anchors.centerIn: parent
                                        text: monWrap.modelData.disabled ? "Disabled" : "Active"
                                        color: monWrap.modelData.disabled ? Theme.textFeedMuted : Theme.green
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                    }
                                }
                            ]

                            Row {
                                spacing: 10
                                Layout.alignment: Qt.AlignVCenter

                                SettingsToggle {
                                    visible: monWrap.canToggleDisable
                                    checked: !monWrap.draft.disabled
                                    onToggled: page.updateDraft(monWrap.modelData, { disabled: !monWrap.draft.disabled })
                                }

                                SettingsButton {
                                    text: "Apply"
                                    variant: monWrap.dirty ? "primary" : "subtle"
                                    compact: true
                                    onClicked: page.applyMonitorDraft(monWrap.modelData)
                                }
                            }
                        }

                        // Resolution & Refresh
                        SettingsRow {
                            visible: !monWrap.draft.disabled
                            showDivider: true
                            title: "Resolution & Refresh"
                            subtitle: "Select a mode reported by this display."

                            SettingsSegmented {
                                visible: monWrap.modes.length > 0 && monWrap.modes.length <= 4
                                compact: true
                                currentValue: String(monWrap.draft.mode || "")
                                model: {
                                    const out = [];
                                    for (let i = 0; i < monWrap.modes.length; i++) {
                                        const lbl = String(monWrap.modes[i].label || "").replace(" @ ", " · ");
                                        out.push({ id: monWrap.modes[i].mode, label: lbl });
                                    }
                                    return out;
                                }
                                onSelected: id => page.updateDraft(monWrap.modelData, { mode: id })
                            }

                            Flow {
                                visible: monWrap.modes.length > 4
                                Layout.maximumWidth: Math.max(240, page.width * 0.48)
                                spacing: 6

                                Repeater {
                                    model: monWrap.modes
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property bool sel: String(monWrap.draft.mode) === String(modelData.mode)
                                        implicitWidth: modeLbl.implicitWidth + 16
                                        implicitHeight: 26
                                        radius: 7
                                        color: sel
                                            ? Theme.alpha(Theme.textPrimary, 0.16)
                                            : (modeMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.10) : Theme.alpha(Theme.textPrimary, 0.05))

                                        Text {
                                            id: modeLbl
                                            anchors.centerIn: parent
                                            text: String(modelData.label || "").replace(" @ ", " · ")
                                            color: parent.sel ? Theme.textPrimary : Theme.textSubtext0
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            font.weight: parent.sel ? Font.DemiBold : Font.Normal
                                        }

                                        MouseArea {
                                            id: modeMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: page.updateDraft(monWrap.modelData, { mode: modelData.mode })
                                        }
                                    }
                                }
                            }
                        }

                        // Scale
                        SettingsRow {
                            visible: !monWrap.draft.disabled
                            showDivider: true
                            title: "Display Scale"
                            subtitle: "Logical UI scaling factor for this monitor."

                            SettingsSegmented {
                                compact: true
                                currentValue: page._nearestScaleId(monWrap.draft.scale)
                                model: page._scaleChoices(monWrap.draft.scale)
                                onSelected: id => page.updateDraft(monWrap.modelData, { scale: Number(id) })
                            }
                        }

                        // Orientation
                        SettingsRow {
                            visible: !monWrap.draft.disabled
                            showDivider: true
                            title: "Orientation"
                            subtitle: "Rotate display output in 90° increments."

                            SettingsSegmented {
                                compact: true
                                currentValue: String(monWrap.draft.transform || 0)
                                model: [
                                    { id: "0", label: "0°" },
                                    { id: "1", label: "90°" },
                                    { id: "2", label: "180°" },
                                    { id: "3", label: "270°" }
                                ]
                                onSelected: id => page.updateDraft(monWrap.modelData, { transform: Number(id) })
                            }
                        }

                        // Position (only relevant for multi-monitor setups)
                        SettingsRow {
                            visible: !monWrap.draft.disabled && PowerDisplayService.displays.length > 1
                            showDivider: true
                            title: "Position"
                            subtitle: "Placement relative to other connected displays."

                            SettingsSegmented {
                                compact: true
                                currentValue: String(monWrap.draft.position || "auto")
                                model: [
                                    { id: "0x0",        label: "0x0" },
                                    { id: "auto",       label: "auto" },
                                    { id: "auto-right", label: "auto-right" },
                                    { id: "auto-left",  label: "auto-left" }
                                ]
                                onSelected: id => page.updateDraft(monWrap.modelData, { position: id })
                            }
                        }
                    }
                }
            }

            SettingsGroup {
                title: "Brightness & Color"

                SettingsSlider {
                    showDivider: false
                    label: "Screen Brightness"
                    hint: "Adjusts internal backlight via brightnessctl."
                    from: 5
                    to: 100
                    stepSize: 5
                    value: PowerDisplayService.brightnessPercent
                    valueText: PowerDisplayService.brightnessPercent + "%"
                    onValueEdited: v => PowerDisplayService.setBrightnessPercent(v)
                }

                SettingsRow {
                    title: "Night Light"
                    subtitle: "Reduces blue light using on-demand hyprsunset."

                    SettingsToggle {
                        checked: PowerDisplayService.nightLightEnabled
                        onToggled: PowerDisplayService.toggleNightLight()
                    }
                }

                SettingsSlider {
                    label: "Color Temperature"
                    hint: "Warmer values (lower K) reduce eye strain at night."
                    from: 2500
                    to: 6000
                    stepSize: 250
                    enabled: PowerDisplayService.nightLightEnabled
                    value: PowerDisplayService.nightLightTemp
                    valueText: PowerDisplayService.nightLightTemp + " K"
                    onValueEdited: v => PowerDisplayService.setNightLightTemp(v)
                }

                SettingsRow {
                    title: "Auto-Rotate Screen"
                    subtitle: "Automatically rotates display using auto-rotate.service."

                    SettingsToggle {
                        checked: PowerDisplayService.autoRotateEnabled
                        onToggled: PowerDisplayService.toggleAutoRotate()
                    }
                }
            }

            SettingsGroup {
                title: "Related Settings"

                SettingsNavRow {
                    showDivider: false
                    icon: "󰁹"
                    title: "Power"
                    subtitle: "Power Saver 48 Hz mode, charge limit, and idle dim/lock"
                    onClicked: page.selectSubTab("power")
                }

                SettingsNavRow {
                    icon: "󰌌"
                    title: "Shortcuts"
                    subtitle: "Searchable Hyprland and NOVA keybinds"
                    onClicked: page.navigateRequested("shortcuts", "")
                }
            }
        }

        // ============================================================
        // SUB-TAB 2: SOUND
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === "sound"
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Output (Speakers & Headphones)"
                badgeText: AudioService.audioMuted ? "Muted" : (AudioService.volumePercent + "%")
                badgeColor: AudioService.audioMuted ? Theme.red : Theme.textSecondary

                headerRight: [
                    SettingsButton {
                        icon: "󰑓"
                        variant: "ghost"
                        compact: true
                        onClicked: {
                            AudioService.refreshAudioSinks();
                            AudioService.refreshAudioSources();
                        }
                    }
                ]

                SettingsSlider {
                    showDivider: false
                    label: "Output Volume"
                    hint: "Controls default PipeWire output volume."
                    from: 0
                    to: 100
                    stepSize: 5
                    value: AudioService.volumePercent
                    valueText: AudioService.audioMuted ? "Muted" : (AudioService.volumePercent + "%")
                    onValueEdited: v => AudioService.setVolumePercent(v)
                }

                SettingsRow {
                    title: "Mute Output"
                    subtitle: "Silence all audio playback on the default output."

                    SettingsToggle {
                        checked: AudioService.audioMuted
                        onToggled: AudioService.toggleMute()
                    }
                }

                Repeater {
                    model: AudioService.audioSinks

                    delegate: SettingsRow {
                        id: sinkRow
                        required property var modelData
                        readonly property bool isVirtual: String(modelData.name || "") === "nova_voice_echo_ref"

                        showDivider: true
                        interactive: true
                        icon: AudioService.audioSinkIcon(modelData)
                        iconColor: modelData.isDefault ? Theme.textPrimary : Theme.textSubtext0
                        title: String(modelData.label || "Output")
                        subtitle: sinkRow.isVirtual
                            ? "Echo-cancel reference sink for voice calls"
                            : String(modelData.description || modelData.name || "")

                        titleRight: [
                            Rectangle {
                                visible: sinkRow.isVirtual
                                implicitWidth: vSinkTxt.implicitWidth + 12
                                implicitHeight: 18
                                radius: 9
                                color: Theme.alpha(Theme.textPrimary, 0.10)

                                Text {
                                    id: vSinkTxt
                                    anchors.centerIn: parent
                                    text: "Virtual"
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }
                            }
                        ]

                        Row {
                            spacing: 8
                            Layout.alignment: Qt.AlignVCenter

                            Rectangle {
                                visible: !!sinkRow.modelData.isDefault
                                anchors.verticalCenter: parent.verticalCenter
                                implicitWidth: sinkActTxt.implicitWidth + 14
                                implicitHeight: 22
                                radius: 11
                                color: Theme.alpha(Theme.green, 0.16)

                                Text {
                                    id: sinkActTxt
                                    anchors.centerIn: parent
                                    text: "Active"
                                    color: Theme.green
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }

                            SettingsButton {
                                visible: !sinkRow.modelData.isDefault
                                text: "Use"
                                variant: "subtle"
                                compact: true
                                onClicked: AudioService.setDefaultAudioSink(sinkRow.modelData.name)
                            }
                        }
                    }
                }
            }

            SettingsGroup {
                title: "Input (Microphone & Echo Cancel)"
                badgeText: AudioService.micMuted
                    ? "Muted"
                    : (AudioService.echoCancelActive ? "Echo Cancel Active" : (AudioService.micVolumePercent + "%"))
                badgeColor: AudioService.micMuted
                    ? Theme.red
                    : (AudioService.echoCancelActive ? Theme.green : Theme.textSecondary)

                SettingsSlider {
                    showDivider: false
                    label: "Microphone Gain"
                    hint: "Controls default PipeWire input level."
                    from: 0
                    to: 100
                    stepSize: 5
                    value: AudioService.micVolumePercent
                    valueText: AudioService.micMuted ? "Muted" : (AudioService.micVolumePercent + "%")
                    onValueEdited: v => AudioService.setMicVolumePercent(v)
                }

                SettingsRow {
                    title: "Mute Microphone"
                    subtitle: "Quickly disable input capture across all apps."

                    SettingsToggle {
                        checked: AudioService.micMuted
                        onToggled: AudioService.toggleMicMute()
                    }
                }

                Repeater {
                    model: AudioService.audioSources

                    delegate: SettingsRow {
                        required property var modelData
                        showDivider: true
                        interactive: true
                        icon: AudioService.audioSourceIcon(modelData)
                        iconColor: modelData.isDefault ? Theme.textPrimary : Theme.textSubtext0
                        title: String(modelData.label || "Microphone")
                        subtitle: String(modelData.description || modelData.name || "")

                        titleRight: [
                            Rectangle {
                                visible: !!modelData.isEchoCancel
                                implicitWidth: ecTxt.implicitWidth + 12
                                implicitHeight: 18
                                radius: 9
                                color: Theme.alpha(Theme.textPrimary, 0.10)

                                Text {
                                    id: ecTxt
                                    anchors.centerIn: parent
                                    text: "Echo Cancel"
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }
                            }
                        ]

                        Row {
                            spacing: 8
                            Layout.alignment: Qt.AlignVCenter

                            Rectangle {
                                visible: !!modelData.isDefault
                                anchors.verticalCenter: parent.verticalCenter
                                implicitWidth: srcActTxt.implicitWidth + 14
                                implicitHeight: 22
                                radius: 11
                                color: Theme.alpha(Theme.green, 0.16)

                                Text {
                                    id: srcActTxt
                                    anchors.centerIn: parent
                                    text: "Active"
                                    color: Theme.green
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }

                            SettingsButton {
                                visible: !modelData.isDefault
                                text: "Use"
                                variant: "subtle"
                                compact: true
                                onClicked: AudioService.setDefaultAudioSource(modelData.name)
                            }
                        }
                    }
                }
            }

            SettingsGroup {
                title: "Related Settings"

                SettingsNavRow {
                    showDivider: false
                    icon: "󰍬"
                    title: "Voice & Vision"
                    subtitle: "Offline wake word, barge-in RMS, and Computer Use"
                    onClicked: page.navigateRequested("voice", "")
                }

                SettingsNavRow {
                    icon: "󰂯"
                    title: "Bluetooth"
                    subtitle: "Manage paired wireless headphones and audio devices"
                    onClicked: page.selectSubTab("bluetooth")
                }
            }
        }

        // ============================================================
        // SUB-TAB 3: NETWORK
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === "network"
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Wi-Fi & Ethernet"
                badgeText: NetworkService.isWired
                    ? "Ethernet"
                    : (NetworkService.wifiSsid.length > 0
                        ? NetworkService.wifiSsid
                        : (NetworkService.wifiEnabled ? "Disconnected" : "Off"))
                badgeColor: NetworkService.networkConnected ? Theme.green : Theme.textFeedMuted

                headerRight: [
                    SettingsButton {
                        text: NetworkService.wifiActivelyScanning ? "Scanning…" : "Scan"
                        variant: "subtle"
                        compact: true
                        enabled: NetworkService.wifiEnabled && !NetworkService.wifiActivelyScanning
                        onClicked: NetworkService.requestWifiRescan()
                    },
                    SettingsToggle {
                        checked: NetworkService.wifiEnabled
                        onToggled: NetworkService.toggleWifi()
                    }
                ]

                SettingsRow {
                    showDivider: false
                    title: NetworkService.isWired ? "Ethernet Connected" : (NetworkService.wifiEnabled ? "Wi-Fi Radio Enabled" : "Wi-Fi Radio Off")
                    subtitle: NetworkService.wifiStatusError.length > 0
                        ? NetworkService.wifiStatusError
                        : (NetworkService.networkConnected
                            ? (NetworkService.isWired ? "Using wired network interface." : ("Connected to " + NetworkService.wifiSsid))
                            : (NetworkService.wifiEnabled ? "Choose a network below to connect." : "Turn Wi-Fi on to scan for nearby networks."))
                }

                // Inline Wi-Fi password prompt drawer
                Rectangle {
                    visible: page.wifiPskSsid.length > 0
                    Layout.fillWidth: true
                    implicitHeight: pskCol.implicitHeight + 28
                    color: Theme.alpha(Theme.textPrimary, 0.03)

                    ColumnLayout {
                        id: pskCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: 16
                        anchors.rightMargin: 16
                        anchors.topMargin: 14
                        spacing: 10

                        Text {
                            text: "Enter password for \"" + page.wifiPskSsid + "\" (" + page.wifiPskReason + ")"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                                radius: 8
                                color: wifiPskIn.activeFocus
                                    ? Theme.alpha(Theme.textPrimary, 0.11)
                                    : Theme.alpha(Theme.textPrimary, 0.06)

                                Behavior on color { ColorAnimation { duration: 120 } }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 10
                                    spacing: 8

                                    TextInput {
                                        id: wifiPskIn
                                        Layout.fillWidth: true
                                        color: Theme.textPrimary
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                        echoMode: page.showWifiPsk ? TextInput.Normal : TextInput.Password
                                        selectByMouse: true
                                        selectionColor: Theme.selectionBg
                                        selectedTextColor: Theme.textPrimary
                                        clip: true
                                        text: page.wifiPskText
                                        onTextChanged: page.wifiPskText = text

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            visible: wifiPskIn.text.length === 0
                                            text: "Wi-Fi passphrase…"
                                            color: Theme.textFeedMuted
                                            font.family: Theme.fontUI
                                            font.pixelSize: 12
                                        }
                                    }

                                    Text {
                                        text: page.showWifiPsk ? "󰈉" : "󰈈"
                                        color: wifiEyeMouse.containsMouse ? Theme.textPrimary : Theme.textSubtle
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 15

                                        MouseArea {
                                            id: wifiEyeMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: page.showWifiPsk = !page.showWifiPsk
                                        }
                                    }
                                }
                            }

                            SettingsButton {
                                text: "Cancel"
                                variant: "ghost"
                                compact: true
                                onClicked: {
                                    page.wifiPskSsid = "";
                                    page.wifiPskText = "";
                                }
                            }

                            SettingsButton {
                                text: "Connect"
                                variant: "primary"
                                compact: true
                                enabled: page.wifiPskText.length > 0
                                onClicked: {
                                    const target = page.wifiPskSsid;
                                    const psk = page.wifiPskText;
                                    page.wifiPskSsid = "";
                                    page.wifiPskText = "";
                                    NetworkService.wifiConnectWithPsk(target, psk);
                                }
                            }
                        }
                    }
                }

                // Empty state when Wi-Fi is on but list empty
                Rectangle {
                    visible: NetworkService.wifiEnabled && NetworkService.wifiNetworks.length === 0
                    Layout.fillWidth: true
                    implicitHeight: 54
                    color: "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: NetworkService.wifiActivelyScanning ? "Scanning for nearby networks…" : "No Wi-Fi networks found yet. Click Scan."
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                }

                Repeater {
                    model: NetworkService.wifiNetworks

                    delegate: SettingsRow {
                        id: netRow
                        required property var modelData
                        readonly property string ssid: String(modelData.name || "")
                        readonly property bool isBusy: NetworkService.wifiBusySsid === netRow.ssid
                        readonly property int sigPct: NetworkService.wifiSignalPercent(modelData)

                        showDivider: true
                        interactive: true
                        icon: NetworkService.wifiSignalIcon(netRow.modelData)
                        iconColor: netRow.modelData.connected ? Theme.green : Theme.textSubtext0
                        title: netRow.ssid
                        subtitle: netRow.isBusy
                            ? (NetworkService.wifiBusyAction || "Working…")
                            : (NetworkService.wifiSecurityLabel(modelData) + " · " + netRow.sigPct + "%" + (modelData.known ? " · Saved" : ""))

                        Row {
                            spacing: 6
                            Layout.alignment: Qt.AlignVCenter

                            Rectangle {
                                visible: !!netRow.modelData.connected
                                anchors.verticalCenter: parent.verticalCenter
                                implicitWidth: wifiConnTxt.implicitWidth + 14
                                implicitHeight: 22
                                radius: 11
                                color: Theme.alpha(Theme.green, 0.16)

                                Text {
                                    id: wifiConnTxt
                                    anchors.centerIn: parent
                                    text: "Connected"
                                    color: Theme.green
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }

                            SettingsButton {
                                visible: !!netRow.modelData.connected
                                text: "Disconnect"
                                variant: "subtle"
                                compact: true
                                enabled: !netRow.isBusy
                                onClicked: NetworkService.wifiDisconnectNet(netRow.modelData)
                            }

                            SettingsButton {
                                visible: !netRow.modelData.connected
                                text: netRow.isBusy ? "…" : "Connect"
                                variant: "subtle"
                                compact: true
                                enabled: !netRow.isBusy
                                onClicked: NetworkService.wifiConnect(netRow.modelData)
                            }

                            SettingsButton {
                                visible: !!netRow.modelData.known
                                icon: "󰆴"
                                variant: "danger"
                                compact: true
                                enabled: !netRow.isBusy
                                onClicked: NetworkService.wifiForgetNet(netRow.modelData)
                            }
                        }
                    }
                }
            }

            SettingsGroup {
                title: "Related Settings"

                SettingsNavRow {
                    showDivider: false
                    icon: "󰂯"
                    title: "Bluetooth"
                    subtitle: "Paired accessories, device battery, and discovery scan"
                    onClicked: page.selectSubTab("bluetooth")
                }

                SettingsNavRow {
                    icon: "󰨇"
                    title: "Diagnostics"
                    subtitle: "Memory usage, PipeWire xruns, logs, and restarts"
                    onClicked: page.navigateRequested("diagnostics", "")
                }
            }
        }

        // ============================================================
        // SUB-TAB 4: BLUETOOTH
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === "bluetooth"
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Bluetooth Devices"
                badgeText: !BluetoothService.btEnabled
                    ? "Off"
                    : (BluetoothService.btConnectedCount > 0
                        ? (BluetoothService.btConnectedCount + " connected")
                        : (BluetoothService.btDiscovering ? "Scanning…" : "On"))
                badgeColor: BluetoothService.btConnectedCount > 0 ? Theme.green : Theme.textFeedMuted

                headerRight: [
                    SettingsButton {
                        text: BluetoothService.btDiscovering ? "Stop scan" : "Scan"
                        variant: "subtle"
                        compact: true
                        enabled: BluetoothService.btEnabled
                        onClicked: {
                            if (BluetoothService.btDiscovering) BluetoothService.setBtDiscovering(false);
                            else BluetoothService.requestBtScan();
                        }
                    },
                    SettingsToggle {
                        checked: BluetoothService.btEnabled
                        onToggled: BluetoothService.toggleBluetooth()
                    }
                ]

                SettingsRow {
                    visible: !BluetoothService.btEnabled || BluetoothService.btStatusError.length > 0 || BluetoothService.btDevices.length === 0
                    showDivider: false
                    title: !BluetoothService.btEnabled
                        ? "Bluetooth Radio Off"
                        : (BluetoothService.btStatusError.length > 0 ? "Bluetooth Notice" : "No Devices Found")
                    subtitle: !BluetoothService.btEnabled
                        ? "Turn Bluetooth on to connect paired devices or scan for new ones."
                        : (BluetoothService.btStatusError.length > 0
                            ? BluetoothService.btStatusError
                            : (BluetoothService.btDiscovering ? "Searching for nearby discoverable devices…" : "Click Scan to discover nearby Bluetooth devices."))
                }

                Repeater {
                    model: BluetoothService.btEnabled ? BluetoothService.btDevices : []

                    delegate: SettingsRow {
                        id: btRow
                        required property var modelData
                        required property int index
                        readonly property string addr: String(modelData.address || "")
                        readonly property string devName: String(modelData.name || modelData.deviceName || btRow.addr || "Device")
                        readonly property bool isPaired: !!(modelData.paired || modelData.bonded)
                        readonly property bool isBusy: BluetoothService.btBusyAddress === btRow.addr
                        readonly property int batPct: BluetoothService.btDeviceBattery(modelData)

                        showDivider: btRow.index > 0
                        interactive: true
                        icon: BluetoothService.btDeviceIcon(btRow.modelData)
                        iconColor: btRow.modelData.connected ? Theme.green : Theme.textSubtext0
                        title: btRow.devName
                        subtitle: {
                            if (btRow.isBusy) return BluetoothService.btBusyAction || "Working…";
                            if (modelData.connected) return "Connected" + (btRow.batPct >= 0 ? (" · Battery " + btRow.batPct + "%") : "");
                            if (btRow.isPaired) return "Paired";
                            return "Available";
                        }

                        Row {
                            spacing: 6
                            Layout.alignment: Qt.AlignVCenter

                            SettingsButton {
                                visible: !!btRow.modelData.connected
                                text: "Disconnect"
                                variant: "subtle"
                                compact: true
                                enabled: !btRow.isBusy
                                onClicked: BluetoothService.btDisconnect(btRow.modelData)
                            }

                            SettingsButton {
                                visible: !btRow.modelData.connected && btRow.isPaired
                                text: btRow.isBusy ? "…" : "Connect"
                                variant: "subtle"
                                compact: true
                                enabled: !btRow.isBusy
                                onClicked: BluetoothService.btConnect(btRow.modelData)
                            }

                            SettingsButton {
                                visible: !btRow.modelData.connected && !btRow.isPaired
                                text: btRow.isBusy ? "…" : "Pair"
                                variant: "subtle"
                                compact: true
                                enabled: !btRow.isBusy
                                onClicked: BluetoothService.btPairAndConnect(btRow.modelData)
                            }

                            SettingsButton {
                                visible: btRow.isPaired
                                icon: "󰆴"
                                variant: "danger"
                                compact: true
                                enabled: !btRow.isBusy
                                onClicked: BluetoothService.btForget(btRow.modelData)
                            }
                        }
                    }
                }
            }

            SettingsGroup {
                title: "Related Settings"

                SettingsNavRow {
                    showDivider: false
                    icon: "󰕾"
                    title: "Sound"
                    subtitle: "Switch audio output and microphone routing"
                    onClicked: page.selectSubTab("sound")
                }

                SettingsNavRow {
                    icon: "󰤨"
                    title: "Network"
                    subtitle: "Wi-Fi networks, saved connections, and Ethernet status"
                    onClicked: page.selectSubTab("network")
                }
            }
        }

        // ============================================================
        // SUB-TAB 5: POWER
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === "power"
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Battery & Efficiency"
                badgeText: PowerDisplayService.hasBattery
                    ? (PowerDisplayService.batteryPercent + "%" + (PowerDisplayService.batteryCharging ? " · Charging" : (PowerDisplayService.batteryFull ? " · Full" : "")))
                    : "AC Power"
                badgeColor: PowerDisplayService.batteryCritical
                    ? Theme.red
                    : (PowerDisplayService.batteryWarning
                        ? Theme.peach
                        : ((PowerDisplayService.batteryCharging || PowerDisplayService.batteryFull) ? Theme.green : Theme.textSecondary))

                SettingsRow {
                    visible: PowerDisplayService.hasBattery
                    showDivider: false
                    title: "Battery Level"
                    subtitle: PowerDisplayService.batteryCharging
                        ? "Charging on AC power."
                        : (PowerDisplayService.batteryFull ? "Fully charged." : "Running on battery.")

                    RowLayout {
                        spacing: 12

                        Rectangle {
                            Layout.preferredWidth: 164
                            Layout.preferredHeight: 6
                            radius: 3
                            color: Theme.alpha(Theme.textPrimary, 0.14)

                            Rectangle {
                                height: parent.height
                                radius: 3
                                width: parent.width * Math.max(0, Math.min(1, PowerDisplayService.batteryPercent / 100))
                                color: PowerDisplayService.batteryCritical
                                    ? Theme.red
                                    : (PowerDisplayService.batteryWarning ? Theme.peach : Theme.textPrimary)
                                Behavior on width {
                                    enabled: page._barReady
                                    NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                                }
                            }
                        }

                        Rectangle {
                            Layout.preferredWidth: 74
                            implicitHeight: 26
                            radius: 6
                            color: Theme.alpha(Theme.textPrimary, 0.07)

                            Text {
                                anchors.centerIn: parent
                                text: PowerDisplayService.batteryPercent + "%"
                                color: Theme.textPrimary
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }

                SettingsRow {
                    showDivider: PowerDisplayService.hasBattery
                    title: "Power Saver Mode"
                    subtitle: "Switches CPU power profile and drops internal display refresh rate to 48 Hz."

                    SettingsToggle {
                        checked: PowerDisplayService.powerSaverActive
                        onToggled: PowerDisplayService.togglePowerSaver()
                    }
                }

                SettingsRow {
                    showDivider: true
                    title: "80% Battery Charge Limit"
                    subtitle: PowerDisplayService.chargeLimitAvailable
                        ? "Protects battery lifespan via hp-charge-limit-rs."
                        : "Managed by hp-charge-limit-rs (may require password if polkit prompts)."

                    SettingsToggle {
                        checked: PowerDisplayService.chargeLimitEnabled
                        onToggled: PowerDisplayService.toggleChargeLimit()
                    }
                }
            }

            SettingsGroup {
                title: "Idle & Sleep"

                SettingsRow {
                    showDivider: false
                    title: "Stay Awake"
                    subtitle: "Inhibits automatic screen dim, lock, and sleep while enabled."

                    SettingsToggle {
                        checked: PowerDisplayService.stayAwakeEnabled
                        onToggled: PowerDisplayService.toggleStayAwake()
                    }
                }

                SettingsRow {
                    title: "Idle Daemon (hypridle)"
                    subtitle: PowerDisplayService.hypridleActive
                        ? "Running — dims after 5 min, locks after 10 min."
                        : "Stopped — automatic idle dim and lock are disabled."

                    SettingsToggle {
                        checked: PowerDisplayService.hypridleActive
                        onToggled: PowerDisplayService.toggleHypridle()
                    }
                }
            }

            SettingsGroup {
                title: "Related Settings"

                SettingsNavRow {
                    showDivider: false
                    icon: "󰍹"
                    title: "Display"
                    subtitle: "Refresh rate, brightness, Night Light, and monitor layout"
                    onClicked: page.selectSubTab("display")
                }

                SettingsNavRow {
                    icon: "󰨇"
                    title: "Diagnostics"
                    subtitle: "Memory usage, PipeWire xruns, logs, and restarts"
                    onClicked: page.navigateRequested("diagnostics", "")
                }
            }
        }
    }

    // Slim right-edge scroll indicator
    Rectangle {
        visible: page.contentHeight > page.height
        width: 4
        radius: 2
        color: Theme.alpha(Theme.textPrimary, 0.16)
        anchors.right: parent.right
        anchors.rightMargin: 4
        height: Math.max(28, page.height * (page.height / Math.max(1, page.contentHeight)))
        y: (page.contentY / Math.max(1, page.contentHeight - page.height)) * (page.height - height)
    }
}
