import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// System & Hardware -> Display sub-page (lazy-loaded).
ColumnLayout {
    id: sub

    signal toastRequested(string msg, bool isErr)
    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)

    property var monitorDrafts: ({})

    Layout.fillWidth: true
    spacing: 24

    function _modesOf(m) {
        const raw = (m && m.availableModes) ? m.availableModes : null;
        if (!raw || raw.length === undefined || raw.length === 0) return [];
        const out = [];
        for (let i = 0; i < raw.length; i++) out.push(raw[i]);
        return out;
    }

    function _matchAvailableMode(m, fallback) {
        const modes = sub._modesOf(m);
        for (let i = 0; i < modes.length; i++) {
            if (modes[i].w === m.width && modes[i].h === m.height && Math.abs(modes[i].hz - m.refreshRate) <= 1) {
                return modes[i].mode;
            }
        }
        return fallback;
    }

    function _defaultDraftFor(m) {
        const mode = (m.width > 0 && m.height > 0)
            ? (m.width + "x" + m.height + "@" + Number(m.refreshRate || 60).toFixed(2))
            : "preferred";
        return {
            mode: sub._matchAvailableMode(m, mode),
            scale: Math.round(Number(m.scale || 1) * 100) / 100,
            transform: Math.round(Number(m.transform || 0)),
            position: (Number(m.x || 0) === 0 && Number(m.y || 0) === 0) ? "0x0" : (m.x + "x" + m.y),
            disabled: !!m.disabled
        };
    }

    function draftFor(m) {
        if (!m || !m.name) return ({ mode: "preferred", scale: 1, transform: 0, position: "auto", disabled: false });
        const d = sub.monitorDrafts[m.name];
        return d ? d : sub._defaultDraftFor(m);
    }

    function updateDraft(m, patch) {
        if (!m || !m.name) return;
        const next = Object.assign({}, sub.monitorDrafts);
        next[m.name] = Object.assign({}, sub.draftFor(m), patch);
        sub.monitorDrafts = next;
    }

    function isDraftDirty(m) {
        const live = sub._defaultDraftFor(m);
        const cur = sub.draftFor(m);
        return cur.mode !== live.mode
            || Math.abs(Number(cur.scale) - Number(live.scale)) > 0.01
            || Number(cur.transform) !== Number(live.transform)
            || String(cur.position) !== String(live.position)
            || !!cur.disabled !== !!live.disabled;
    }

    function applyMonitorDraft(m) {
        const cur = sub.draftFor(m);
        PowerDisplayService.applyMonitorConfig(m.name, cur.mode, cur.position, cur.scale, cur.transform, cur.disabled);
        sub.toastRequested("Applied settings to " + m.name, false);
    }

    function _scaleChoices() {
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

    Connections {
        target: PowerDisplayService
        function onDisplaysChanged() {
            const next = {};
            const list = PowerDisplayService.displays || [];
            for (let i = 0; i < list.length; i++) {
                const m = list[i];
                if (m && m.name && sub.monitorDrafts[m.name] && sub.isDraftDirty(m)) {
                    next[m.name] = sub.monitorDrafts[m.name];
                }
            }
            sub.monitorDrafts = next;
        }
    }

    SettingsGroup {
        title: "Displays & Monitors"
        badgeText: PowerDisplayService.displays.length + (PowerDisplayService.displays.length === 1 ? " display" : " displays")
        badgeColor: Theme.textSecondary
        subtitle: "Apply changes live via Hyprland. Saving writes to ~/.config/hypr/" + PowerDisplayService.monitorsConfigName + " without touching " + PowerDisplayService.hyprConfigFileName + "."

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
                        sub.toastRequested("No external monitor connected", true);
                        return;
                    }
                    PowerDisplayService.setDisplayCastMode(id);
                    sub.toastRequested("Switched display mode to " + id, false);
                }
            }
        }

        Repeater {
            model: PowerDisplayService.displays

            delegate: ColumnLayout {
                id: monWrap
                required property var modelData
                readonly property var draft: sub.draftFor(monWrap.modelData)
                readonly property bool dirty: sub.isDraftDirty(monWrap.modelData)
                readonly property var modes: sub._modesOf(monWrap.modelData)
                readonly property bool canToggleDisable: PowerDisplayService.displays.length > 1

                Layout.fillWidth: true
                spacing: 0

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
                            onToggled: sub.updateDraft(monWrap.modelData, { disabled: !monWrap.draft.disabled })
                        }

                        SettingsButton {
                            text: "Apply"
                            variant: monWrap.dirty ? "primary" : "subtle"
                            compact: true
                            onClicked: sub.applyMonitorDraft(monWrap.modelData)
                        }
                    }
                }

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
                        onSelected: id => sub.updateDraft(monWrap.modelData, { mode: id })
                    }

                    Flow {
                        visible: monWrap.modes.length > 4
                        Layout.maximumWidth: Math.max(240, sub.width * 0.48)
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
                                    onClicked: sub.updateDraft(monWrap.modelData, { mode: modelData.mode })
                                }
                            }
                        }
                    }
                }

                SettingsRow {
                    visible: !monWrap.draft.disabled
                    showDivider: true
                    title: "Display Scale"
                    subtitle: "Logical UI scaling factor for this monitor."

                    SettingsSegmented {
                        compact: true
                        currentValue: sub._nearestScaleId(monWrap.draft.scale)
                        model: sub._scaleChoices()
                        onSelected: id => sub.updateDraft(monWrap.modelData, { scale: Number(id) })
                    }
                }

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
                        onSelected: id => sub.updateDraft(monWrap.modelData, { transform: Number(id) })
                    }
                }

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
                        onSelected: id => sub.updateDraft(monWrap.modelData, { position: id })
                    }
                }
            }
        }
    }

    SettingsGroup {
        title: "Brightness & Color"

        SettingsSlider {
            visible: PowerDisplayService.hasBacklight
            showDivider: false
            label: "Screen Brightness"
            hint: "Adjusts internal backlight natively via logind / sysfs."
            from: 5
            to: 100
            stepSize: 5
            value: PowerDisplayService.brightnessPercent
            valueText: PowerDisplayService.brightnessPercent + "%"
            onValueEdited: v => PowerDisplayService.setBrightnessPercent(v)
        }

        SettingsRow {
            showDivider: PowerDisplayService.hasBacklight
            title: "Night Light"
            subtitle: "Reduces blue light natively via Wayland gamma control."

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
            visible: PowerDisplayService.hasAutoRotate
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
            onClicked: sub.selectSubTab("power")
        }

        SettingsNavRow {
            icon: "󰌌"
            title: "Shortcuts"
            subtitle: "Searchable Hyprland and NOVA keybinds"
            onClicked: sub.navigateRequested("shortcuts", "")
        }
    }
}
