import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Column 2 (316px): 2x2 Selector Pills · Sliders + Wave Battery · 4x2 Quick Toggles.
ColumnLayout {
    id: col

    property string rightPanelMode: ""

    signal toggleOverlay(string mode)
    signal wifiRadioToggled(bool willEnable)
    signal btRadioToggled(bool willEnable)

    Layout.minimumWidth: 316
    Layout.preferredWidth: 316
    Layout.maximumWidth: 316
    Layout.fillHeight: true
    spacing: Theme.spaceSm

    // Section 1 (118px): 2x2 Wide Selector Pills (56px each)
    GridLayout {
        Layout.fillWidth: true
        Layout.minimumHeight: 118
        Layout.preferredHeight: 118
        Layout.maximumHeight: 118
        columns: 2
        rowSpacing: Theme.spaceSm
        columnSpacing: Theme.spaceSm

        SelectorPill {
            icon: NetworkService.networkIcon
            title: NetworkService.isWired ? "Ethernet" : "Wi-Fi"
            subtitle: {
                if (NetworkService.isWired) return "Connected";
                if (!NetworkService.wifiEnabled) return "Off";
                if (NetworkService.wifiSsid.length > 0) return NetworkService.wifiSsid;
                return "Not connected";
            }
            accentColor: Theme.accent
            active: NetworkService.wifiEnabled || NetworkService.networkConnected
            connected: NetworkService.networkConnected
            viewing: col.rightPanelMode === "wifi"
            acceptRightClick: true
            onClicked: col.toggleOverlay("wifi")
            onRightClicked: {
                const willEnable = !NetworkService.wifiEnabled;
                NetworkService.toggleWifi();
                col.wifiRadioToggled(willEnable);
            }
        }

        SelectorPill {
            icon: BluetoothService.btEnabled ? "󰂯" : "󰂲"
            title: "Bluetooth"
            subtitle: {
                if (!BluetoothService.btEnabled) return "Off";
                if (BluetoothService.btConnectedCount > 1) return BluetoothService.btConnectedCount + " connected";
                if (BluetoothService.btConnectedName.length > 0) return BluetoothService.btConnectedName;
                return "On";
            }
            accentColor: Theme.lavender
            active: BluetoothService.btEnabled
            connected: BluetoothService.btConnectedCount > 0
            viewing: col.rightPanelMode === "bluetooth"
            acceptRightClick: true
            onClicked: col.toggleOverlay("bluetooth")
            onRightClicked: {
                const willEnable = !BluetoothService.btEnabled;
                if (!willEnable) BluetoothService.setBtDiscovering(false);
                BluetoothService.toggleBluetooth();
                col.btRadioToggled(willEnable);
            }
        }

        SelectorPill {
            icon: AudioService.audioMuted ? "󰖁" : "󰋋"
            title: "Sound"
            subtitle: AudioService.audioMuted ? "Muted" : AudioService.defaultSinkShortName
            accentColor: Theme.cyan
            active: !AudioService.audioMuted
            connected: !AudioService.audioMuted
            muted: AudioService.audioMuted
            viewing: col.rightPanelMode === "sound"
            acceptRightClick: true
            onClicked: col.toggleOverlay("sound")
            onRightClicked: AudioService.toggleMute()
        }

        SelectorPill {
            icon: "󰍹"
            title: "Display"
            subtitle: PowerDisplayService.displayCastLabel
            accentColor: Theme.mauve
            active: true
            connected: PowerDisplayService.hasExternalMonitor
            viewing: col.rightPanelMode === "display"
            onClicked: col.toggleOverlay("display")
        }
    }

    // Section 2 (88px): Frosted Slider Cards + Framed Wave Battery Card
    RowLayout {
        Layout.fillWidth: true
        Layout.minimumHeight: 88
        Layout.preferredHeight: 88
        Layout.maximumHeight: 88
        spacing: Theme.spaceSm

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.spaceSm

            SliderTile {
                icon: "󰖨"
                accentColor: Theme.yellow
                fraction: PowerDisplayService.brightnessPercent / 100.0
                onSetValueFraction: frac => PowerDisplayService.setBrightnessPercent(frac * 100)
                onStepDelta: delta => PowerDisplayService.setBrightnessPercent(PowerDisplayService.brightnessPercent + delta)
            }

            SliderTile {
                icon: AudioService.volumeIcon
                iconOffsetX: AudioService.volumeIcon === "󰕿" ? -1.5 : 0
                iconClickable: true
                accentColor: Theme.accent
                fraction: AudioService.volumePercent / 100.0
                muted: AudioService.audioMuted
                onIconClicked: AudioService.toggleMute()
                onSetValueFraction: frac => AudioService.setVolumePercent(frac * 100)
                onStepDelta: delta => AudioService.adjustVolume(delta)
            }
        }

        BatteryWaveCard {}
    }

    // Section 3 (130px): 4x2 Icon Toggles (62px each)
    GridLayout {
        Layout.fillWidth: true
        Layout.minimumHeight: 130
        Layout.preferredHeight: 130
        Layout.maximumHeight: 130
        columns: 4
        rowSpacing: Theme.spaceSm
        columnSpacing: Theme.spaceSm

        // Row 1: Night · Awake · 80% Cap · Saver
        QuickToggleTile {
            icon: "󰖔"
            active: PowerDisplayService.nightLightEnabled
            accentColor: Theme.peach
            onClicked: PowerDisplayService.toggleNightLight()
            onWheelStep: dir => PowerDisplayService.adjustNightLightTemp(dir * 250)
        }

        QuickToggleTile {
            icon: "󰅶"
            active: PowerDisplayService.stayAwakeEnabled
            accentColor: Theme.yellow
            onClicked: PowerDisplayService.toggleStayAwake()
        }

        QuickToggleTile {
            icon: PowerDisplayService.chargeLimitEnabled ? "󰂀" : "󰁹"
            active: PowerDisplayService.chargeLimitEnabled
            accentColor: Theme.green
            hoverBoostWhenActive: true
            onClicked: PowerDisplayService.toggleChargeLimit()
        }

        QuickToggleTile {
            icon: ""
            iconSize: 15
            active: PowerDisplayService.powerSaverActive
            accentColor: Theme.green
            activeIconColor: Theme.green
            onClicked: PowerDisplayService.togglePowerSaver()
        }

        // Row 2: Rotate · DND · Mic · Mute
        QuickToggleTile {
            icon: PowerDisplayService.autoRotateEnabled ? "󰑵" : "󰑷"
            active: PowerDisplayService.autoRotateEnabled
            accentColor: Theme.cyan
            onClicked: PowerDisplayService.toggleAutoRotate()
        }

        QuickToggleTile {
            icon: NotifService.dnd ? "󰍶" : "󰍷"
            active: NotifService.dnd
            accentColor: Theme.mauve
            onClicked: NotifService.toggleDnd()
        }

        QuickToggleTile {
            icon: AudioService.micMuted ? "󰍭" : "󰍬"
            active: AudioService.micMuted
            accentColor: Theme.red
            onClicked: AudioService.toggleMicMute()
        }

        QuickToggleTile {
            icon: AudioService.audioMuted ? "󰖁" : "󰕾"
            active: AudioService.audioMuted
            accentColor: Theme.red
            onClicked: AudioService.toggleMute()
        }
    }
}
