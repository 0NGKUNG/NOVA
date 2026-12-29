import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../config"
import "../../components"
import "../../services"

// Borderless bottom-docked horizontal wallpaper carousel with live background preview,
// Solid Black mode, and a dark "+ Import" card backed by XDG Desktop Portal.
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
    property int _wheelAccum: 0
    property real _enterProgress: 0.0

    readonly property var carouselItems: {
        const out = [{ kind: "solid", name: "Solid Black", path: "", url: "" }];
        const list = WallpaperService.items || [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            if (!it || !it.path) continue;
            out.push({
                kind: "image",
                name: String(it.name || ""),
                path: String(it.path || ""),
                url: String(it.url || "")
            });
        }
        out.push({ kind: "import", name: "Import Image", path: "", url: "" });
        return out;
    }

    readonly property var currentItem: {
        const arr = win.carouselItems;
        if (win.selectedIndex >= 0 && win.selectedIndex < arr.length) return arr[win.selectedIndex];
        return arr[0];
    }

    function isCommittedItem(item) {
        if (!item) return false;
        if (item.kind === "solid") return WallpaperService.solidBlack;
        if (item.kind === "image") return !WallpaperService.solidBlack && WallpaperService.wallpaperPath === item.path;
        return false;
    }

    function scrollToIndex(idx, instant) {
        if (wallStrip.width <= 0 || win.carouselItems.length === 0) return;
        const cardW = 204;
        const gap = 12;
        const totalW = win.carouselItems.length * cardW + Math.max(0, win.carouselItems.length - 1) * gap;
        const maxX = Math.max(0, totalW - wallStrip.width);
        const target = Math.max(0, Math.min(maxX, idx * (cardW + gap) - (wallStrip.width - cardW) * 0.5));
        if (instant) {
            scrollAnim.stop();
            wallStrip.contentX = target;
        } else {
            scrollAnim.to = target;
            scrollAnim.restart();
        }
    }

    function previewAt(idx) {
        const arr = win.carouselItems;
        if (idx < 0 || idx >= arr.length) return;
        const item = arr[idx];
        if (!item) return;
        if (item.kind === "solid") {
            WallpaperService.setPreviewSolidBlack();
        } else if (item.kind === "image") {
            WallpaperService.setPreviewWallpaper(item.path);
        }
        // Highlighting the "import" card keeps the current preview intact.
    }

    function selectIndex(idx, preview) {
        const arr = win.carouselItems;
        if (arr.length === 0) return;
        const clamped = Math.max(0, Math.min(arr.length - 1, idx));
        win.selectedIndex = clamped;
        win.scrollToIndex(clamped, false);
        if (preview) win.previewAt(clamped);
    }

    function stepBy(delta) {
        win.selectIndex(win.selectedIndex + delta, true);
    }

    function commitCurrent() {
        const item = win.currentItem;
        if (!item) return;
        if (item.kind === "import") {
            WallpaperService.importFromDialog();
            return;
        }
        if (item.kind === "solid") {
            WallpaperService.setSolidBlack();
        } else if (item.kind === "image") {
            WallpaperService.setWallpaper(item.path);
        }
        WallpaperService.pickerOpen = false;
    }

    function syncSelectedIndex() {
        const arr = win.carouselItems;
        if (WallpaperService.solidBlack) {
            win.selectedIndex = 0;
        } else {
            let found = -1;
            for (let i = 0; i < arr.length; i++) {
                if (arr[i].kind === "image" && arr[i].path === WallpaperService.wallpaperPath) {
                    found = i;
                    break;
                }
            }
            win.selectedIndex = found >= 0 ? found : (arr.length > 2 ? 1 : 0);
        }
        Qt.callLater(() => win.scrollToIndex(win.selectedIndex, true));
    }

    HyprlandFocusController {
        id: focusCtrl
        targetWindow: win
        focusItem: keyHost
        active: WallpaperService.pickerOpen
    }

    NumberAnimation {
        id: enterAnim
        target: win
        property: "_enterProgress"
        from: 0.0
        to: 1.0
        duration: 190
        easing.type: Easing.OutCubic
    }

    NumberAnimation {
        id: scrollAnim
        target: wallStrip
        property: "contentX"
        duration: 165
        easing.type: Easing.OutCubic
    }

    Component.onCompleted: {
        win.syncSelectedIndex();
        enterAnim.restart();
        Qt.callLater(() => keyHost.forceActiveFocus());
    }

    Connections {
        target: WallpaperService
        function onItemsChanged() {
            if (!WallpaperService.previewActive) win.syncSelectedIndex();
        }
    }

    // Transparent full-screen click catcher so the live wallpaper behind stays unobstructed.
    MouseArea {
        anchors.fill: parent
        onClicked: WallpaperService.cancelPicker()
    }

    Item {
        id: keyHost
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 28
        width: Math.min(win.width - 64, 1060)
        height: 244
        focus: true
        opacity: win._enterProgress
        transform: Translate {
            y: (1.0 - win._enterProgress) * 18
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                WallpaperService.cancelPicker();
            } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down) {
                event.accepted = true;
                win.stepBy(1);
            } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Up) {
                event.accepted = true;
                win.stepBy(-1);
            } else if (event.key === Qt.Key_Home) {
                event.accepted = true;
                win.selectIndex(0, true);
            } else if (event.key === Qt.Key_End) {
                event.accepted = true;
                win.selectIndex(win.carouselItems.length - 1, true);
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                event.accepted = true;
                win.commitCurrent();
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusXl
            color: Theme.alpha(Theme.glassPanel, 0.92)

            // Absorb clicks inside the dock so they don't dismiss the picker.
            MouseArea {
                anchors.fill: parent
                onClicked: mouse => mouse.accepted = true
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 18
                anchors.rightMargin: 18
                anchors.topMargin: 14
                anchors.bottomMargin: 12
                spacing: 10

                // Top control strip: name + status · fit · palette · Apply · rescan · close
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    spacing: 10

                    Text {
                        Layout.maximumWidth: 260
                        text: win.currentItem ? win.currentItem.name : "Wallpaper"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        readonly property string badgeText: {
                            const it = win.currentItem;
                            if (!it) return "";
                            if (it.kind === "import") return "Add from Files";
                            return win.isCommittedItem(it) ? "Active" : "Preview";
                        }
                        readonly property bool isActiveBadge: win.isCommittedItem(win.currentItem)
                        implicitWidth: statusLbl.implicitWidth + 14
                        implicitHeight: 20
                        radius: 10
                        color: isActiveBadge ? Theme.accentTint : Theme.surfaceCard

                        Text {
                            id: statusLbl
                            anchors.centerIn: parent
                            text: parent.badgeText
                            color: parent.isActiveBadge ? Theme.accent : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Fit mode pills (dimmed on Solid Black)
                    Row {
                        spacing: 3
                        opacity: (win.currentItem && win.currentItem.kind === "solid") ? 0.45 : 1.0
                        Behavior on opacity { NumberAnimation { duration: 140 } }

                        Repeater {
                            model: [
                                { id: "cover", label: "Cover" },
                                { id: "contain", label: "Contain" },
                                { id: "fill", label: "Fill" }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool active: WallpaperService.fitMode === modelData.id
                                implicitWidth: fitLbl.implicitWidth + 12
                                implicitHeight: 24
                                radius: Theme.radiusSm
                                color: active ? Theme.accentTint : (fitMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                                Behavior on color { ColorAnimation { duration: 120 } }

                                Text {
                                    id: fitLbl
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    color: active ? Theme.accent : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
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

                    // Palette quick strip: Auto + Catppuccin preset dots
                    Row {
                        spacing: 5
                        Rectangle {
                            readonly property bool isAuto: WallpaperService.accentMode === "auto"
                            implicitWidth: autoRow.implicitWidth + 12
                            implicitHeight: 24
                            radius: Theme.radiusSm
                            anchors.verticalCenter: parent.verticalCenter
                            color: isAuto ? Theme.accentTint : (autoMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)

                            Row {
                                id: autoRow
                                anchors.centerIn: parent
                                spacing: 5
                                Rectangle {
                                    width: 8
                                    height: 8
                                    radius: 4
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: WallpaperService.dynamicAccent.length > 0 ? WallpaperService.dynamicAccent : Theme.accent
                                }
                                Text {
                                    text: "Auto"
                                    color: WallpaperService.accentMode === "auto" ? Theme.accent : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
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

                        Repeater {
                            model: Theme.accentPresetNames
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool active: WallpaperService.accentMode === "preset" && WallpaperService.accentPreset === String(modelData)
                                width: active ? 16 : 12
                                height: active ? 16 : 12
                                radius: active ? 8 : 6
                                anchors.verticalCenter: parent.verticalCenter
                                color: Theme.accentColorFor(String(modelData))
                                opacity: active ? 1.0 : (dotMa.containsMouse ? 0.95 : 0.62)
                                Behavior on width { NumberAnimation { duration: 120 } }
                                Behavior on height { NumberAnimation { duration: 120 } }
                                Behavior on opacity { NumberAnimation { duration: 120 } }

                                MouseArea {
                                    id: dotMa
                                    anchors.fill: parent
                                    anchors.margins: -3
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: WallpaperService.setAccentPreset(String(modelData))
                                }
                            }
                        }
                    }

                    // Primary Apply / Import pill
                    Rectangle {
                        readonly property bool isImport: !!(win.currentItem && win.currentItem.kind === "import")
                        implicitWidth: applyLbl.implicitWidth + 20
                        implicitHeight: 26
                        radius: Theme.radiusSm
                        color: applyMa.containsMouse ? Theme.alpha(Theme.accent, 0.88) : Theme.accent

                        Text {
                            id: applyLbl
                            anchors.centerIn: parent
                            text: parent.isImport ? "Import" : "Apply"
                            color: Theme.textOnAccent
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Bold
                        }
                        MouseArea {
                            id: applyMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.commitCurrent()
                        }
                    }

                    // Rescan button
                    Rectangle {
                        Layout.preferredWidth: 26
                        Layout.preferredHeight: 26
                        radius: Theme.radiusSm
                        color: rescanMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard
                        Text {
                            anchors.centerIn: parent
                            text: Icons.refresh
                            color: WallpaperService.loading ? Theme.accent : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: rescanMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: WallpaperService.rescan()
                        }
                    }

                    // Close button
                    Rectangle {
                        Layout.preferredWidth: 26
                        Layout.preferredHeight: 26
                        radius: Theme.radiusSm
                        color: closeMa.containsMouse ? Theme.dangerTint : Theme.surfaceCard
                        Text {
                            anchors.centerIn: parent
                            text: Icons.close
                            color: closeMa.containsMouse ? Theme.red : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                        }
                        MouseArea {
                            id: closeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: WallpaperService.cancelPicker()
                        }
                    }
                }

                // Horizontal scrolling wallpaper strip
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    ListView {
                        id: wallStrip
                        anchors.fill: parent
                        orientation: ListView.Horizontal
                        spacing: 12
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        leftMargin: 4
                        rightMargin: 4
                        model: win.carouselItems

                        delegate: Item {
                            id: cardSlot
                            required property var modelData
                            required property int index
                            readonly property bool isSelected: win.selectedIndex === index
                            readonly property bool isCommitted: win.isCommittedItem(modelData)

                            width: 204
                            height: wallStrip.height

                            Rectangle {
                                id: cardFrame
                                anchors.centerIn: parent
                                width: 204
                                height: 134
                                radius: Theme.radiusLg
                                color: cardSlot.isSelected
                                    ? Theme.accent
                                    : (cardMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                                scale: cardSlot.isSelected ? 1.03 : (cardMa.containsMouse ? 1.01 : 1.0)
                                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                Behavior on color { ColorAnimation { duration: 120 } }

                                Rectangle {
                                    anchors.fill: parent
                                    anchors.margins: cardSlot.isSelected ? 3 : 0
                                    radius: cardSlot.isSelected ? (Theme.radiusLg - 2) : Theme.radiusLg
                                    clip: true
                                    color: (cardSlot.modelData.kind === "solid" || cardSlot.modelData.kind === "import")
                                        ? Theme.wallpaperBlack
                                        : Theme.surfaceRecessed

                                    // Solid Black option
                                    Column {
                                        visible: cardSlot.modelData.kind === "solid"
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: -6
                                        spacing: 6
                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: "󰽥"
                                            color: Theme.textMuted
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 28
                                        }
                                    }

                                    // Image wallpaper thumbnail
                                    Image {
                                        visible: cardSlot.modelData.kind === "image"
                                        anchors.fill: parent
                                        source: cardSlot.modelData.kind === "image" ? cardSlot.modelData.url : ""
                                        sourceSize: Qt.size(408, 268)
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        cache: true
                                    }

                                    // Black "+ Import" card
                                    Column {
                                        visible: cardSlot.modelData.kind === "import"
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: -6
                                        spacing: 8
                                        Rectangle {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            width: 42
                                            height: 42
                                            radius: 21
                                            color: cardMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard
                                            Behavior on color { ColorAnimation { duration: 120 } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: Icons.plus
                                                color: Theme.textPrimary
                                                font.family: Theme.fontUI
                                                font.pixelSize: 22
                                                font.weight: Font.Medium
                                            }
                                        }
                                    }

                                    // Bottom label scrim for all card types
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: 26
                                        color: Theme.alpha(Theme.surfaceScrim, 0.85)

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 9
                                            anchors.rightMargin: 9
                                            spacing: 6

                                            Text {
                                                Layout.fillWidth: true
                                                text: cardSlot.modelData.kind === "import"
                                                    ? "Import"
                                                    : String(cardSlot.modelData.name || "")
                                                color: Theme.textPrimary
                                                font.family: Theme.fontUI
                                                font.pixelSize: 10
                                                font.weight: cardSlot.isSelected ? Font.DemiBold : Font.Normal
                                                elide: Text.ElideRight
                                            }

                                            Rectangle {
                                                visible: cardSlot.isCommitted
                                                implicitWidth: actTxt.implicitWidth + 8
                                                implicitHeight: 15
                                                radius: 7
                                                color: Theme.accent
                                                Text {
                                                    id: actTxt
                                                    anchors.centerIn: parent
                                                    text: "Active"
                                                    color: Theme.textOnAccent
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 8
                                                    font.weight: Font.Bold
                                                }
                                            }
                                        }
                                    }
                                }

                                MouseArea {
                                    id: cardMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        keyHost.forceActiveFocus();
                                        if (cardSlot.modelData.kind === "import") {
                                            win.selectedIndex = cardSlot.index;
                                            WallpaperService.importFromDialog();
                                            return;
                                        }
                                        if (cardSlot.isSelected) {
                                            win.commitCurrent();
                                        } else {
                                            win.selectIndex(cardSlot.index, true);
                                        }
                                    }
                                    onDoubleClicked: {
                                        win.selectedIndex = cardSlot.index;
                                        win.commitCurrent();
                                    }
                                }
                            }
                        }
                    }

                    // Convert mouse wheel vertical/horizontal scroll into smooth carousel stepping + live preview.
                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: wheel => {
                            const delta = Math.abs(wheel.angleDelta.x) > Math.abs(wheel.angleDelta.y)
                                ? -wheel.angleDelta.x
                                : wheel.angleDelta.y;
                            if (delta === 0) return;
                            if ((delta > 0 && win._wheelAccum < 0) || (delta < 0 && win._wheelAccum > 0)) {
                                win._wheelAccum = 0;
                            }
                            win._wheelAccum += delta;
                            if (Math.abs(win._wheelAccum) >= 60) {
                                const step = win._wheelAccum > 0 ? -1 : 1;
                                win._wheelAccum = 0;
                                win.stepBy(step);
                            }
                        }
                    }
                }

                // Bottom micro-hint row
                Text {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 16
                    horizontalAlignment: Text.AlignHCenter
                    text: "Scroll or ← → to preview · Enter to apply · Esc to cancel"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                }
            }
        }
    }
}
