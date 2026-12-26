import QtQuick
import Quickshell
import "."

// Cross-service orchestrator: connects pure hardware/daemon signals to UI state
// (IslandState, NotifService, desktop notifications) so individual services stay decoupled.
QtObject {
    id: root

    function _syncFullscreen(fs) {
        IslandState.fullscreenSuppressed = fs;
        NotifService.fullscreenSuppressed = fs;
        if (fs) {
            IslandState.clearTransient();
            NotifService.dismissToast();
            NetworkService.setWifiScanning(false);
            BluetoothService.setBtDiscovering(false);
            if (IslandState.open) IslandState.close();
        }
    }

    function _sendDesktopNotif(appName, iconName, title, body) {
        Quickshell.execDetached(["notify-send", "-a", appName, "-i", iconName, title, body]);
    }

    Component.onCompleted: {
        _syncFullscreen(DesktopService.fullscreenActive);
    }

    property Connections desktopConn: Connections {
        target: DesktopService
        function onFullscreenChanged(active) {
            root._syncFullscreen(active);
        }
        function onKeyboardLayoutOsdRequested() {
            IslandState.showTransient("layout", 1250);
        }
    }

    property Connections audioConn: Connections {
        target: AudioService
        function onVolumeOsdRequested() {
            IslandState.showTransient("volume", 1350);
        }
    }

    property Connections powerDisplayConn: Connections {
        target: PowerDisplayService
        function onBrightnessOsdRequested() {
            IslandState.showTransient("brightness", 1350);
        }
    }

    property Connections networkConn: Connections {
        target: NetworkService
        function onConnectivityNotify(appName, iconName, title, body) {
            root._sendDesktopNotif(appName, iconName, title, body);
        }
    }

    property Connections bluetoothConn: Connections {
        target: BluetoothService
        function onConnectivityNotify(appName, iconName, title, body) {
            root._sendDesktopNotif(appName, iconName, title, body);
        }
    }
}
