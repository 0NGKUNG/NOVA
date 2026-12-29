import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../config"
import "../../components"
import "../../services"

// Lazy-loaded, strictly borderless floating Wallpaper & Dynamic Palette picker.
PanelWindow {
    id: win

    WlrLayershell.namespace: "nova-wallpaper-picker"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: focusCtrl.keyboardFocus

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    color: "transparent"

    property int selectedIndex: 0

    HyprlandFocusController {
        id: focusCtrl
        targetWindow: win
        focusItem: keyHost
        active: WallpaperService.pickerOpen
    }

    function selectCurrent() {
        const list = WallpaperService.items || [];
        if (win.selectedIndex >= 0 && win.selectedIndex < list.length && list[win.selectedIndex]) {
            WallpaperService.setWallpaper(String(list[win.selectedIndex].path || ""));
        }
    }

    function syncSelectedIndex() {
        const list = WallpaperService.items || [];
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].path === WallpaperService.wallpaperPath) {
                win.selectedIndex = i;
                return;
            }
        }
        win.selectedIndex = 0;
    }

    Component.onCompleted: {
        win.syncSelectedIndex();
        Qt.callLater(() => keyHost.forceActiveFocus());
    }

    Connections {
        target: WallpaperService
        function onItemsChanged() { win.syncSelectedIndex(); }
    }

    // Dim backdrop (click outside to dismiss)
    Rectangle {
        anchors.fill: parent
        color: Theme.alpha(Theme.surfaceScrim, 0.72)

        MouseArea {
            anchors.fill: parent
            onClicked: WallpaperService.closePicker()
        }
    }

    Item {
        id: keyHost
        anchors.centerIn: parent
        width: Math.min(880, win.width - 80)
        height: Math.min(560, win.height - 80)
        focus: true

        Keys.onPressed: event => {
            const list = WallpaperService.items || [];
            const cols = 3;
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                WallpaperService.closePicker();
            } else if (event.key === Qt.Key_Right) {
                event.accepted = true;
                if (list.length > 0) win.selectedIndex = Math.min(list.length - 1, win.selectedIndex + 1);
            } else if (event.key === Qt.Key_Left) {
                event.accepted = true;
                if (list.length > 0) win.selectedIndex = Math.max(0, win.selectedIndex - 1);
            } else if (event.key === Qt.Key_Down) {
                event.accepted = true;
                if (list.length > 0) win.selectedIndex = Math.min(list.length - 1, win.selectedIndex + cols);
            } else if (event.key === Qt.Key_Up) {
                event.accepted = true;
                if (list.length > 0) win.selectedIndex = Math.max(0, win.selectedIndex - cols);
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                win.selectCurrent();
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusXl
            color: Theme.glassPanel

            MouseArea {
                anchors.fill: parent
                onClicked: mouse => mouse.accepted = true
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 18
                spacing: 12

                // Header bar: Title · Fit Mode · Rescan · Close
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        text: "Wallpaper & Palette"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }

                    Item { Layout.fillWidth: true }

                    Row {
                        spacing: 4
                        Repeater {
                            model: [
                                { id: "cover", label: "Cover" },
                                { id: "contain", label: "Contain" },
                                { id: "fill", label: "Fill" }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool active: WallpaperService.fitMode === modelData.id
                                implicitWidth: fitLbl.implicitWidth + 16
                                implicitHeight: 26
                                radius: Theme.radiusSm
                                color: active ? Theme.accentTint : (fitMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                                Behavior on color { ColorAnimation { duration: 120 } }
                                Text {
                                    id: fitLbl
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    color: active ? Theme.accent : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: active ? Font.DemiBold : Font.Normal
                                }
                                MouseArea {
                                    id: fitMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: WallpaperService.setFitMode(modelData.id)
                                }
                            }
                        }
                    }

                    Rectangle {
                        implicitWidth: rescanLbl.implicitWidth + 16
                        implicitHeight: 26
                        radius: Theme.radiusSm
                        color: rescanMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard
                        Text {
                            id: rescanLbl
                            anchors.centerIn: parent
                            text: WallpaperService.loading ? "Scanning…" : "Rescan"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                        MouseArea {
                            id: rescanMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: WallpaperService.rescan()
                        }
                    }

                    Rectangle {
                        width: 26
                        height: 26
                        radius: Theme.radiusSm
                        color: closeMa.containsMouse ? Theme.dangerTint : Theme.surfaceCard
                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: closeMa.containsMouse ? Theme.red : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                        }
                        MouseArea {
                            id: closeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: WallpaperService.closePicker()
                        }
                    }
                }

                // Palette bar: Auto from Wallpaper + extracted swatches + 10 Catppuccin presets
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 42
                    radius: Theme.radiusLg
                    color: Theme.surfaceRecessed

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 10

                        Rectangle {
                            readonly property bool isAuto: WallpaperService.accentMode === "auto"
                            implicitWidth: autoRow.implicitWidth + 16
                            implicitHeight: 26
                            radius: Theme.radiusSm
                            color: isAuto ? Theme.accentTint : (autoMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                            Row {
                                id: autoRow
                                anchors.centerIn: parent
                                spacing: 6
                                Rectangle {
                                    width: 10
                                    height: 10
                                    radius: 5
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: WallpaperService.dynamicAccent.length > 0 ? WallpaperService.dynamicAccent : Theme.accent
                                }
                                Text {
                                    text: "Auto from Wallpaper"
                                    color: WallpaperService.accentMode === "auto" ? Theme.accent : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: WallpaperService.accentMode === "auto" ? Font.DemiBold : Font.Normal
                                }
                            }
                            MouseArea {
                                id: autoMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: WallpaperService.setAccentMode("auto")
                            }
                        }

                        Row {
                            visible: (WallpaperService.swatches || []).length > 0
                            spacing: 4
                            Repeater {
                                model: WallpaperService.swatches || []
                                delegate: Rectangle {
                                    required property var modelData
                                    width: 10
                                    height: 10
                                    radius: 5
                                    color: String(modelData || Theme.accent)
                                    opacity: WallpaperService.accentMode === "auto" ? 1.0 : 0.45
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Row {
                            spacing: 6
                            Repeater {
                                model: Theme.accentPresetNames
                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool active: WallpaperService.accentMode === "preset" && WallpaperService.accentPreset === String(modelData)
                                    width: active ? 20 : 14
                                    height: active ? 20 : 14
                                    radius: active ? 10 : 7
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: Theme.accentColorFor(String(modelData))
                                    opacity: active ? 1.0 : (swMa.containsMouse ? 0.95 : 0.65)
                                    Behavior on width { NumberAnimation { duration: 120 } }
                                    Behavior on height { NumberAnimation { duration: 120 } }
                                    Behavior on opacity { NumberAnimation { duration: 120 } }
                                    MouseArea {
                                        id: swMa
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

                // 3-column Wallpaper Thumbnail Grid
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    GridView {
                        id: wallGrid
                        anchors.fill: parent
                        cellWidth: Math.floor(width / 3)
                        cellHeight: 168
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        model: WallpaperService.items || []

                        delegate: Item {
                            id: cell
                            required property var modelData
                            required property int index
                            readonly property bool isActive: WallpaperService.wallpaperPath === String(modelData.path || "")
                            readonly property bool isSelected: win.selectedIndex === index

                            width: wallGrid.cellWidth
                            height: wallGrid.cellHeight

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 5
                                radius: Theme.radiusLg
                                clip: true
                                color: cell.isActive ? Theme.accentTint : (cell.isSelected || cellMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                                scale: cellMa.containsMouse ? 1.015 : 1.0
                                Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                                Image {
                                    anchors.fill: parent
                                    anchors.margins: cell.isActive ? 3 : 0
                                    source: String(cell.modelData.url || "")
                                    sourceSize: Qt.size(420, 260)
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: true
                                }

                                // Subtle bottom filename scrim
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    height: 28
                                    color: Theme.surfaceScrim

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 6

                                        Text {
                                            Layout.fillWidth: true
                                            text: String(cell.modelData.name || "")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            elide: Text.ElideRight
                                        }

                                        Rectangle {
                                            visible: cell.isActive
                                            implicitWidth: actLbl.implicitWidth + 10
                                            implicitHeight: 16
                                            radius: 8
                                            color: Theme.accent
                                            Text {
                                                id: actLbl
                                                anchors.centerIn: parent
                                                text: "Active"
                                                color: Theme.textOnAccent
                                                font.family: Theme.fontUI
                                                font.pixelSize: 9
                                                font.weight: Font.Bold
                                            }
                                        }
                                    }
                                }

                                MouseArea {
                                    id: cellMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onEntered: win.selectedIndex = cell.index
                                    onClicked: {
                                        win.selectedIndex = cell.index;
                                        WallpaperService.setWallpaper(String(cell.modelData.path || ""));
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: (WallpaperService.items || []).length === 0
                        text: WallpaperService.loading
                            ? "Scanning wallpapers…"
                            : "No images found in ~/Pictures/wallpapers"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                }
            }
        }
    }
}
