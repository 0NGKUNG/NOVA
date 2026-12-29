import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// System & Hardware -> Sound sub-page (lazy-loaded).
ColumnLayout {
    id: sub

    signal toastRequested(string msg, bool isErr)
    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)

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
            onClicked: sub.navigateRequested("voice", "")
        }

        SettingsNavRow {
            icon: "󰂯"
            title: "Bluetooth"
            subtitle: "Manage paired wireless headphones and audio devices"
            onClicked: sub.selectSubTab("bluetooth")
        }
    }
}
