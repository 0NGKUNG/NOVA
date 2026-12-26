pragma Singleton

import QtQuick
import Quickshell
import "."

// Thin compatibility facade delegating to pure domain services:
// DesktopService, AudioService, NetworkService, BluetoothService, PowerDisplayService, NotifService.
Singleton {
    id: root

    // ---- Desktop / Clock / Keyboard Layout ----
    readonly property bool fullscreenActive: DesktopService.fullscreenActive
    readonly property string clockText: DesktopService.clockText
    readonly property string timeText: DesktopService.timeText
    readonly property string dateText: DesktopService.dateText
    readonly property string keyboardLayout: DesktopService.keyboardLayout
    function switchKeyboardLayout() { DesktopService.switchKeyboardLayout(); }

    // ---- Audio (PipeWire + pactl) ----
    readonly property var defaultSink: AudioService.defaultSink
    readonly property bool audioReady: AudioService.audioReady
    readonly property bool audioMuted: AudioService.audioMuted
    readonly property var defaultSource: AudioService.defaultSource
    readonly property bool micReady: AudioService.micReady
    readonly property bool micMuted: AudioService.micMuted
    readonly property bool micActive: AudioService.micActive
    readonly property int volumePercent: AudioService.volumePercent
    readonly property string volumeIcon: AudioService.volumeIcon
    readonly property var audioSinks: AudioService.audioSinks
    readonly property string defaultSinkName: AudioService.defaultSinkName
    readonly property string defaultSinkShortName: AudioService.defaultSinkShortName
    function adjustVolume(deltaPercent) { AudioService.adjustVolume(deltaPercent); }
    function toggleMute() { AudioService.toggleMute(); }
    function toggleMicMute() { AudioService.toggleMicMute(); }
    function setVolumePercent(pct) { AudioService.setVolumePercent(pct); }
    function audioSinkIcon(sink) { return AudioService.audioSinkIcon(sink); }
    function refreshAudioSinks() { AudioService.refreshAudioSinks(); }
    function setDefaultAudioSink(sinkName) { AudioService.setDefaultAudioSink(sinkName); }

    // ---- Network (Wi-Fi / Ethernet) ----
    signal wifiNeedsPassword(string ssid, string reason)
    Connections {
        target: NetworkService
        function onWifiNeedsPassword(ssid, reason) { root.wifiNeedsPassword(ssid, reason); }
    }

    readonly property bool wifiEnabled: NetworkService.wifiEnabled
    readonly property var wifiDevice: NetworkService.wifiDevice
    readonly property bool wifiScanning: NetworkService.wifiScanning
    readonly property bool wifiActivelyScanning: NetworkService.wifiActivelyScanning
    readonly property string wifiSsid: NetworkService.wifiSsid
    readonly property var wifiNetworks: NetworkService.wifiNetworks
    readonly property string wifiBusySsid: NetworkService.wifiBusySsid
    readonly property string wifiBusyAction: NetworkService.wifiBusyAction
    readonly property string wifiStatusError: NetworkService.wifiStatusError
    readonly property bool networkConnected: NetworkService.networkConnected
    readonly property bool isWired: NetworkService.isWired
    readonly property string networkIcon: NetworkService.networkIcon

    property bool wifiPanelOpen: false
    onWifiPanelOpenChanged: {
        if (NetworkService.wifiPanelOpen !== root.wifiPanelOpen) {
            NetworkService.wifiPanelOpen = root.wifiPanelOpen;
        }
    }
    Connections {
        target: NetworkService
        function onWifiPanelOpenChanged() {
            if (root.wifiPanelOpen !== NetworkService.wifiPanelOpen) {
                root.wifiPanelOpen = NetworkService.wifiPanelOpen;
            }
        }
    }

    function setWifiScanning(enabled) { NetworkService.setWifiScanning(enabled); }
    function requestWifiRescan() { NetworkService.requestWifiRescan(); }
    function toggleWifiScanning() { NetworkService.toggleWifiScanning(); }
    function wifiSignalPercent(net) { return NetworkService.wifiSignalPercent(net); }
    function wifiSignalIcon(net) { return NetworkService.wifiSignalIcon(net); }
    function wifiIsSecured(net) { return NetworkService.wifiIsSecured(net); }
    function wifiSecurityLabel(net) { return NetworkService.wifiSecurityLabel(net); }
    function wifiConnect(net) { NetworkService.wifiConnect(net); }
    function wifiConnectWithPsk(ssid, psk) { NetworkService.wifiConnectWithPsk(ssid, psk); }
    function wifiDisconnectNet(net) { NetworkService.wifiDisconnectNet(net); }
    function wifiForgetNet(net) { NetworkService.wifiForgetNet(net); }
    function toggleWifi() { NetworkService.toggleWifi(); }

    // ---- Bluetooth ----
    readonly property var btAdapter: BluetoothService.btAdapter
    readonly property bool btEnabled: BluetoothService.btEnabled
    readonly property bool btDiscovering: BluetoothService.btDiscovering
    readonly property string btBusyAddress: BluetoothService.btBusyAddress
    readonly property string btBusyAction: BluetoothService.btBusyAction
    readonly property string btStatusError: BluetoothService.btStatusError
    readonly property var btConnectedDevice: BluetoothService.btConnectedDevice
    readonly property int btConnectedCount: BluetoothService.btConnectedCount
    readonly property string btConnectedName: BluetoothService.btConnectedName
    readonly property var btDevices: BluetoothService.btDevices

    property bool btPanelOpen: false
    onBtPanelOpenChanged: {
        if (BluetoothService.btPanelOpen !== root.btPanelOpen) {
            BluetoothService.btPanelOpen = root.btPanelOpen;
        }
    }
    Connections {
        target: BluetoothService
        function onBtPanelOpenChanged() {
            if (root.btPanelOpen !== BluetoothService.btPanelOpen) {
                root.btPanelOpen = BluetoothService.btPanelOpen;
            }
        }
    }

    function setBtDiscovering(enabled) { BluetoothService.setBtDiscovering(enabled); }
    function requestBtScan() { BluetoothService.requestBtScan(); }
    function btPairAndConnect(dev) { BluetoothService.btPairAndConnect(dev); }
    function btConnect(dev) { BluetoothService.btConnect(dev); }
    function btDisconnect(dev) { BluetoothService.btDisconnect(dev); }
    function btForget(dev) { BluetoothService.btForget(dev); }
    function btDeviceBattery(dev) { return BluetoothService.btDeviceBattery(dev); }
    function btBatteryIcon(pct) { return BluetoothService.btBatteryIcon(pct); }
    function btDeviceIcon(dev) { return BluetoothService.btDeviceIcon(dev); }
    function toggleBluetooth() { BluetoothService.toggleBluetooth(); }

    // ---- Power & Display ----
    readonly property var battery: PowerDisplayService.battery
    readonly property bool hasBattery: PowerDisplayService.hasBattery
    readonly property int batteryPercent: PowerDisplayService.batteryPercent
    readonly property bool batteryCharging: PowerDisplayService.batteryCharging
    readonly property bool batteryFull: PowerDisplayService.batteryFull
    readonly property bool batteryWarning: PowerDisplayService.batteryWarning
    readonly property bool batteryCritical: PowerDisplayService.batteryCritical
    readonly property string batteryIcon: PowerDisplayService.batteryIcon
    readonly property int brightnessPercent: PowerDisplayService.brightnessPercent
    readonly property bool powerSaverActive: PowerDisplayService.powerSaverActive
    readonly property bool nightLightEnabled: PowerDisplayService.nightLightEnabled
    readonly property int nightLightTemp: PowerDisplayService.nightLightTemp
    readonly property bool chargeLimitEnabled: PowerDisplayService.chargeLimitEnabled
    readonly property bool chargeLimitAvailable: PowerDisplayService.chargeLimitAvailable
    readonly property bool stayAwakeEnabled: PowerDisplayService.stayAwakeEnabled
    readonly property bool autoRotateEnabled: PowerDisplayService.autoRotateEnabled
    readonly property var displays: PowerDisplayService.displays
    readonly property string internalMonitorName: PowerDisplayService.internalMonitorName
    readonly property string externalMonitorName: PowerDisplayService.externalMonitorName
    readonly property bool hasExternalMonitor: PowerDisplayService.hasExternalMonitor
    readonly property string displayCastMode: PowerDisplayService.displayCastMode
    readonly property string displayCastLabel: PowerDisplayService.displayCastLabel

    function refreshBrightness() { PowerDisplayService.refreshBrightness(); }
    function triggerBrightnessOsd() { PowerDisplayService.triggerBrightnessOsd(); }
    function setBrightnessPercent(pct) { PowerDisplayService.setBrightnessPercent(pct); }
    function refreshPowerSaver() { PowerDisplayService.refreshPowerSaver(); }
    function togglePowerSaver() { PowerDisplayService.togglePowerSaver(); }
    function refreshNightLight() { PowerDisplayService.refreshNightLight(); }
    function setNightLight(enabled) { PowerDisplayService.setNightLight(enabled); }
    function toggleNightLight() { PowerDisplayService.toggleNightLight(); }
    function adjustNightLightTemp(deltaK) { PowerDisplayService.adjustNightLightTemp(deltaK); }
    function refreshChargeLimit() { PowerDisplayService.refreshChargeLimit(); }
    function setChargeLimit(enabled) { PowerDisplayService.setChargeLimit(enabled); }
    function toggleChargeLimit() { PowerDisplayService.toggleChargeLimit(); }
    function setStayAwake(enabled) { PowerDisplayService.setStayAwake(enabled); }
    function toggleStayAwake() { PowerDisplayService.toggleStayAwake(); }
    function refreshAutoRotate() { PowerDisplayService.refreshAutoRotate(); }
    function toggleAutoRotate() { PowerDisplayService.toggleAutoRotate(); }
    function refreshDisplays() { PowerDisplayService.refreshDisplays(); }
    function setDisplayCastMode(mode) { PowerDisplayService.setDisplayCastMode(mode); }

    // ---- Notifications ----
    readonly property int notifCount: NotifService.count
    readonly property bool notifDnd: NotifService.dnd
    readonly property string notifIcon: {
        if (notifDnd) return "󰂛";
        if (notifCount > 0) return "󰅸";
        return "󰂚";
    }
}
