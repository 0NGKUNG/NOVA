import QtQuick
import "../../../config"
import "../../../services"

// Minimal notch-native center-locked horizontal wallpaper card strip:
// ONLY background cards — [ Solid Black, ...wallpapers ] (import lives in Settings).
// Center card is ALWAYS the selected card at scale 1.0 (zero overflow/clipping).
Item {
    id: root

    property bool showing: false
    property real animSlowMo: 1.0

    readonly property int cardWidth: 148
    readonly property int cardHeight: 88
    readonly property int cardGap: 14
    readonly property int slotHeight: 104
    readonly property int padX: 14
    readonly property int padY: 10

    property int selectedIndex: 0
    property int _wheelAccum: 0

    readonly property var carouselItems: {
        const out = [{ kind: "solid", path: "", url: "" }];
        const list = WallpaperService.items || [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            if (!it || !it.path) continue;
            out.push({
                kind: "image",
                path: String(it.path || ""),
                url: String(it.url || "")
            });
        }
        return out;
    }

    readonly property int stripHeight: root.slotHeight + root.padY * 2
    readonly property int stripWidth: 500

    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width
    height: root.stripHeight
    opacity: 0.0
    scale: 0.96
    transformOrigin: Item.Top
    visible: opacity > 0.01
    enabled: root.showing
    clip: true

    function focusStrip() {
        stripHost.forceActiveFocus();
    }

    function targetContentX(idx) {
        return idx * (root.cardWidth + root.cardGap) - wallStrip.leftMargin;
    }

    function scrollToIndex(idx, instant) {
        if (wallStrip.width <= 0 || root.carouselItems.length === 0) return;
        const target = root.targetContentX(idx);
        if (instant) {
            scrollAnim.stop();
            wallStrip.contentX = target;
        } else {
            scrollAnim.to = target;
            scrollAnim.restart();
        }
    }

    function previewAt(idx) {
        const arr = root.carouselItems;
        if (idx < 0 || idx >= arr.length) return;
        const item = arr[idx];
        if (!item) return;
        if (item.kind === "solid") {
            WallpaperService.setPreviewSolidBlack();
        } else if (item.kind === "image") {
            WallpaperService.setPreviewWallpaper(item.path);
        }
    }

    function selectIndex(idx, preview, instant) {
        const arr = root.carouselItems;
        if (arr.length === 0) return;
        const clamped = Math.max(0, Math.min(arr.length - 1, idx));
        root.selectedIndex = clamped;
        root.scrollToIndex(clamped, !!instant);
        if (preview) root.previewAt(clamped);
    }

    function stepBy(delta) {
        root.selectIndex(root.selectedIndex + delta, true, false);
    }

    function commitCurrent() {
        const arr = root.carouselItems;
        if (root.selectedIndex < 0 || root.selectedIndex >= arr.length) return;
        const item = arr[root.selectedIndex];
        if (!item) return;
        if (item.kind === "solid") {
            WallpaperService.setSolidBlack();
        } else if (item.kind === "image") {
            WallpaperService.setWallpaper(item.path);
        }
        WallpaperService.pickerOpen = false;
    }

    function syncSelectedIndex() {
        const arr = root.carouselItems;
        if (WallpaperService.solidBlack) {
            root.selectedIndex = 0;
        } else {
            let found = -1;
            for (let i = 0; i < arr.length; i++) {
                if (arr[i].kind === "image" && arr[i].path === WallpaperService.wallpaperPath) {
                    found = i;
                    break;
                }
            }
            root.selectedIndex = found >= 0 ? found : (arr.length > 1 ? 1 : 0);
        }
        root.scrollToIndex(root.selectedIndex, true);
        Qt.callLater(() => root.scrollToIndex(root.selectedIndex, true));
    }

    function debugStripMetrics() {
        const idx = root.selectedIndex;
        const centerX = wallStrip.width * 0.5;
        const cardCenterInView = idx * (root.cardWidth + root.cardGap) - wallStrip.contentX + root.cardWidth * 0.5;
        const overflowTopBot = Math.max(0, root.cardHeight - wallStrip.height);
        let hasImport = false;
        for (let i = 0; i < root.carouselItems.length; i++) {
            if (root.carouselItems[i].kind === "import") hasImport = true;
        }
        return {
            pickerOpen: !!WallpaperService.pickerOpen,
            showing: !!root.showing,
            cardCount: root.carouselItems.length,
            hasImportCard: hasImport,
            selectedIndex: idx,
            stripWidth: root.stripWidth,
            stripHeight: root.stripHeight,
            listWidth: wallStrip.width,
            listHeight: wallStrip.height,
            cardHeight: root.cardHeight,
            cardOverflowPx: overflowTopBot,
            selectedCenterErrorPx: Math.round((cardCenterInView - centerX) * 100) / 100
        };
    }

    NumberAnimation {
        id: scrollAnim
        target: wallStrip
        property: "contentX"
        duration: 170
        easing.type: Easing.OutCubic
    }

    ParallelAnimation {
        id: enterAnim
        SequentialAnimation {
            PauseAnimation { duration: Math.round(15 * root.animSlowMo) }
            NumberAnimation {
                target: root
                property: "opacity"
                to: 1.0
                duration: Math.round(180 * root.animSlowMo)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.38, 0.0, 0.22, 1.0, 1.0, 1.0]
            }
        }
        NumberAnimation {
            target: root
            property: "scale"
            to: 1.0
            duration: Math.round(200 * root.animSlowMo)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0]
        }
    }

    ParallelAnimation {
        id: exitAnim
        NumberAnimation {
            target: root
            property: "opacity"
            to: 0.0
            duration: Math.round(90 * root.animSlowMo)
            easing.type: Easing.OutQuad
        }
        NumberAnimation {
            target: root
            property: "scale"
            to: 0.96
            duration: Math.round(90 * root.animSlowMo)
            easing.type: Easing.OutQuad
        }
    }

    onShowingChanged: {
        if (root.showing) {
            root.syncSelectedIndex();
            exitAnim.stop();
            enterAnim.restart();
            Qt.callLater(() => stripHost.forceActiveFocus());
        } else {
            enterAnim.stop();
            exitAnim.restart();
        }
    }

    Connections {
        target: WallpaperService
        function onItemsChanged() {
            if (root.showing && !WallpaperService.previewActive) root.syncSelectedIndex();
        }
    }

    Item {
        id: stripHost
        anchors.fill: parent
        anchors.leftMargin: root.padX
        anchors.rightMargin: root.padX
        anchors.topMargin: root.padY
        anchors.bottomMargin: root.padY
        focus: root.showing

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                WallpaperService.cancelPicker();
            } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down) {
                event.accepted = true;
                root.stepBy(1);
            } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Up) {
                event.accepted = true;
                root.stepBy(-1);
            } else if (event.key === Qt.Key_Home) {
                event.accepted = true;
                root.selectIndex(0, true, false);
            } else if (event.key === Qt.Key_End) {
                event.accepted = true;
                root.selectIndex(root.carouselItems.length - 1, true, false);
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                event.accepted = true;
                root.commitCurrent();
            }
        }

        ListView {
            id: wallStrip
            anchors.centerIn: parent
            width: Math.min(parent.width, root.stripWidth - root.padX * 2)
            height: root.slotHeight
            orientation: ListView.Horizontal
            spacing: root.cardGap
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            leftMargin: Math.max(0, Math.round((width - root.cardWidth) * 0.5))
            rightMargin: Math.max(0, Math.round((width - root.cardWidth) * 0.5))
            model: root.carouselItems

            onWidthChanged: {
                if (root.showing && !scrollAnim.running) {
                    root.scrollToIndex(root.selectedIndex, true);
                }
            }

            onMovementEnded: {
                if (root.carouselItems.length === 0) return;
                const nearest = Math.round(
                    (wallStrip.contentX + wallStrip.leftMargin) / (root.cardWidth + root.cardGap)
                );
                root.selectIndex(nearest, true, false);
            }

            delegate: Item {
                id: cardSlot
                required property var modelData
                required property int index
                readonly property bool isSelected: root.selectedIndex === index

                width: root.cardWidth
                height: root.slotHeight

                Rectangle {
                    anchors.centerIn: parent
                    width: root.cardWidth
                    height: root.cardHeight
                    radius: Theme.radiusMd
                    color: cardSlot.isSelected
                        ? Theme.accent
                        : (cardMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: cardSlot.isSelected ? 1.0 : 0.86
                    opacity: cardSlot.isSelected ? 1.0 : (cardMa.containsMouse ? 0.85 : 0.65)
                    Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: cardSlot.isSelected ? 3 : 0
                        radius: cardSlot.isSelected ? (Theme.radiusMd - 2) : Theme.radiusMd
                        clip: true
                        color: cardSlot.modelData.kind === "solid"
                            ? Theme.wallpaperBlack
                            : Theme.surfaceRecessed

                        Text {
                            visible: cardSlot.modelData.kind === "solid"
                            anchors.centerIn: parent
                            text: "󰽥"
                            color: Theme.textDim
                            font.family: Theme.fontIcon
                            font.pixelSize: 22
                        }

                        Image {
                            visible: cardSlot.modelData.kind === "image"
                            anchors.fill: parent
                            source: cardSlot.modelData.kind === "image" ? cardSlot.modelData.url : ""
                            sourceSize: Qt.size(296, 176)
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                        }
                    }

                    MouseArea {
                        id: cardMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            stripHost.forceActiveFocus();
                            if (cardSlot.isSelected) {
                                root.commitCurrent();
                            } else {
                                root.selectIndex(cardSlot.index, true, false);
                            }
                        }
                        onDoubleClicked: {
                            root.selectIndex(cardSlot.index, false, false);
                            root.commitCurrent();
                        }
                    }
                }
            }
        }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: wheel => {
                const delta = Math.abs(wheel.angleDelta.x) > Math.abs(wheel.angleDelta.y)
                    ? -wheel.angleDelta.x
                    : wheel.angleDelta.y;
                if (delta === 0) return;
                if ((delta > 0 && root._wheelAccum < 0) || (delta < 0 && root._wheelAccum > 0)) {
                    root._wheelAccum = 0;
                }
                root._wheelAccum += delta;
                if (Math.abs(root._wheelAccum) >= 60) {
                    const step = root._wheelAccum > 0 ? -1 : 1;
                    root._wheelAccum = 0;
                    root.stepBy(step);
                }
            }
        }
    }
}
