import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// System & Hardware hub page (Phase B): live status overview + lazy-loaded sub-pages in system/*.qml.
SettingsPageShell {
    id: page

    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)

    property string activeSubTab: ""

    function _subSource(id) {
        if (id === "display") return Qt.resolvedUrl("system/DisplaySubPage.qml");
        if (id === "appearance") return Qt.resolvedUrl("system/AppearanceSubPage.qml");
        if (id === "sound") return Qt.resolvedUrl("system/SoundSubPage.qml");
        if (id === "network") return Qt.resolvedUrl("system/NetworkSubPage.qml");
        if (id === "bluetooth") return Qt.resolvedUrl("system/BluetoothSubPage.qml");
        if (id === "power") return Qt.resolvedUrl("system/PowerSubPage.qml");
        return "";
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

    onActiveSubTabChanged: page.scrollToTopAndFade()

    Component.onCompleted: page.refreshAll()

    Connections {
        target: PowerDisplayService
        function onMonitorLayoutSaved(ok, msg) {
            page.showToast(msg, !ok);
        }
    }

    // Hub Overview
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
                    const list = page.asList(PowerDisplayService.displays);
                    if (list.length > 0 && list[0]) {
                        return list[0].width + "×" + list[0].height + " · " + list[0].refreshRate + " Hz";
                    }
                    return PowerDisplayService.brightnessPercent + "%";
                }
                onClicked: page.selectSubTab("display")
            }

            SettingsNavRow {
                icon: "󰸉"
                title: "Appearance & Wallpaper"
                subtitle: "Native background wallpaper renderer, picker, and dynamic accent palette"
                statusText: WallpaperService.accentMode === "auto" ? "Auto" : WallpaperService.accentPreset
                onClicked: page.selectSubTab("appearance")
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

    // Lazy Sub-Page Loader
    Loader {
        id: subLoader
        visible: page.activeSubTab !== ""
        active: page.activeSubTab !== ""
        Layout.fillWidth: true
        source: page._subSource(page.activeSubTab)
    }

    Connections {
        target: subLoader.item
        ignoreUnknownSignals: true
        function onToastRequested(msg, isErr) {
            page.showToast(msg, isErr);
        }
        function onSelectSubTab(id) {
            page.selectSubTab(String(id || ""));
        }
        function onNavigateRequested(pageId, subId) {
            page.navigateRequested(pageId, subId);
        }
    }
}
