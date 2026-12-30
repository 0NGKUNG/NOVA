import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// Appearance & Wallpaper sub-page inside System & Hardware settings.
ColumnLayout {
    id: sub

    signal toastRequested(string msg, bool isErr)
    signal selectSubTab(string id)
    signal navigateRequested(string pageId, string subId)

    Layout.fillWidth: true
    spacing: 24

    Component.onCompleted: WallpaperService.refresh()

    SettingsGroup {
        title: "Wallpaper"
        subtitle: "Rendered natively via Quickshell WlrLayer.Background (zero external wallpaper daemon)."

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 170
            radius: Theme.radiusLg
            clip: true
            color: WallpaperService.solidBlack ? Theme.wallpaperBlack : Theme.surfaceRecessed

            Image {
                anchors.fill: parent
                visible: !WallpaperService.solidBlack && WallpaperService.wallpaperUrl.length > 0
                source: WallpaperService.wallpaperUrl
                sourceSize: Qt.size(960, 480)
                fillMode: WallpaperService.fitMode === "contain"
                    ? Image.PreserveAspectFit
                    : (WallpaperService.fitMode === "fill" ? Image.Stretch : Image.PreserveAspectCrop)
                asynchronous: true
                cache: true
            }

            Text {
                anchors.centerIn: parent
                visible: WallpaperService.solidBlack || WallpaperService.wallpaperUrl.length === 0
                text: WallpaperService.solidBlack ? "Solid Black" : "No wallpaper selected"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 36
                color: Theme.surfaceScrim

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 10
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: {
                            if (WallpaperService.solidBlack) return "Solid Black";
                            const p = WallpaperService.wallpaperPath;
                            if (!p) return "None";
                            const idx = p.lastIndexOf("/");
                            return idx >= 0 ? p.slice(idx + 1) : p;
                        }
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }

                    SettingsButton {
                        text: WallpaperService.importing ? "Importing…" : "Import"
                        compact: true
                        enabled: !WallpaperService.importing
                        onClicked: WallpaperService.importFromDialog()
                    }

                    SettingsButton {
                        text: "Choose Wallpaper"
                        variant: "primary"
                        compact: true
                        onClicked: WallpaperService.openPicker()
                    }
                }
            }
        }

        SettingsRow {
            showDivider: false
            title: "Fit Mode"
            subtitle: "How the wallpaper scales across your monitors."

            SettingsSegmented {
                model: [
                    { id: "cover", label: "Cover" },
                    { id: "contain", label: "Contain" },
                    { id: "fill", label: "Fill" }
                ]
                currentValue: WallpaperService.fitMode
                onSelected: id => WallpaperService.setFitMode(id)
            }
        }
    }

    SettingsGroup {
        title: "Dynamic Accent Palette"
        subtitle: "Extract a vibrant accent from your active wallpaper or pick a Catppuccin Mocha preset."

        SettingsRow {
            showDivider: false
            title: "Auto from Wallpaper"
            subtitle: WallpaperService.dynamicAccent.length > 0
                ? ("Extracted accent: " + WallpaperService.dynamicAccent)
                : "Pure-Rust k-means palette extraction"

            SettingsToggle {
                checked: WallpaperService.accentMode === "auto"
                onToggled: WallpaperService.setAccentMode(WallpaperService.accentMode === "auto" ? "preset" : "auto")
            }
        }

        Row {
            visible: (WallpaperService.swatches || []).length > 0
            Layout.leftMargin: 14
            Layout.bottomMargin: 8
            spacing: 8

            Text {
                text: "Extracted:"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 11
                anchors.verticalCenter: parent.verticalCenter
            }

            Repeater {
                model: WallpaperService.swatches || []
                delegate: Rectangle {
                    required property var modelData
                    width: 16
                    height: 16
                    radius: 8
                    color: String(modelData || Theme.accent)
                }
            }
        }

        SettingsRow {
            title: "Catppuccin Mocha Presets"
            subtitle: "Select a preset to switch back from Auto mode."

            Row {
                spacing: 7
                Repeater {
                    model: Theme.accentPresetNames
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool active: WallpaperService.accentMode === "preset" && WallpaperService.accentPreset === String(modelData)
                        width: active ? 22 : 16
                        height: active ? 22 : 16
                        radius: active ? 11 : 8
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.accentColorFor(String(modelData))
                        opacity: active ? 1.0 : (pMa.containsMouse ? 0.95 : 0.68)
                        Behavior on width { NumberAnimation { duration: 120 } }
                        Behavior on height { NumberAnimation { duration: 120 } }
                        MouseArea {
                            id: pMa
                            anchors.fill: parent
                            anchors.margins: -3
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: WallpaperService.setAccentPreset(String(modelData))
                        }
                    }
                }
            }
        }
    }
}
