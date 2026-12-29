import QtQuick
import "../../../config"
import "../../../services"

// Minimal notch-native horizontal wallpaper card strip:
// ONLY background cards — [ Solid Black, ...wallpapers, black + Import ].
// Zero header, zero color dots, zero fit filters, zero labels, zero borders, zero shell spawns.
Item {
    id: root

    property bool showing: false
    property real animSlowMo: 1.0

    readonly property int cardWidth: 152
    readonly property int cardHeight: 92
    readonly property int cardGap: 10
    readonly property int padX: 14
    readonly property int padY: 12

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
        out.push({ kind: "import", path: "", url: "" });
        return out;
    }

    readonly property int stripHeight: root.cardHeight + root.padY * 2
    readonly property int stripWidth: Math.min(
        820,
        Math.max(
            200,
            root.carouselItems.length * root.cardWidth
                + Math.max(0, root.carouselItems.length - 1) * root.cardGap
                + root.padX * 2
        )
    )

    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width
    height: root.stripHeight
    opacity: 0.0
    scale: 0.94
    transformOrigin: Item.Top
    visible: opacity > 0.01
    enabled: root.showing
    clip: true

    function focusStrip() {
        stripHost.forceActiveFocus();
    }

    function scrollToIndex(idx, instant) {
        if (wallStrip.width <= 0 || root.carouselItems.length === 0) return;
        const totalW = root.carouselItems.length * root.cardWidth
            + Math.max(0, root.carouselItems.length - 1) * root.cardGap;
        const maxX = Math.max(0, totalW - wallStrip.width);
        const target = Math.max(
            0,
            Math.min(maxX, idx * (root.cardWidth + root.cardGap) - (wallStrip.width - root.cardWidth) * 0.5)
        );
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

    function selectIndex(idx, preview) {
        const arr = root.carouselItems;
        if (arr.length === 0) return;
        const clamped = Math.max(0, Math.min(arr.length - 1, idx));
        root.selectedIndex = clamped;
        root.scrollToIndex(clamped, false);
        if (preview) root.previewAt(clamped);
    }

    function stepBy(delta) {
        root.selectIndex(root.selectedIndex + delta, true);
    }

    function commitCurrent() {
        const arr = root.carouselItems;
        if (root.selectedIndex < 0 || root.selectedIndex >= arr.length) return;
        const item = arr[root.selectedIndex];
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
            root.selectedIndex = found >= 0 ? found : (arr.length > 2 ? 1 : 0);
        }
        Qt.callLater(() => root.scrollToIndex(root.selectedIndex, true));
    }

    NumberAnimation {
        id: scrollAnim
        target: wallStrip
        property: "contentX"
        duration: 160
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
            to: 0.94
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
                root.selectIndex(0, true);
            } else if (event.key === Qt.Key_End) {
                event.accepted = true;
                root.selectIndex(root.carouselItems.length - 1, true);
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                event.accepted = true;
                root.commitCurrent();
            }
        }

        ListView {
            id: wallStrip
            anchors.fill: parent
            orientation: ListView.Horizontal
            spacing: root.cardGap
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.carouselItems

            delegate: Item {
                id: cardSlot
                required property var modelData
                required property int index
                readonly property bool isSelected: root.selectedIndex === index

                width: root.cardWidth
                height: root.cardHeight

                Rectangle {
                    anchors.centerIn: parent
                    width: root.cardWidth
                    height: root.cardHeight
                    radius: Theme.radiusMd
                    color: cardSlot.isSelected
                        ? Theme.accent
                        : (cardMa.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
                    scale: cardSlot.isSelected ? 1.04 : (cardMa.containsMouse ? 1.015 : 1.0)
                    Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: cardSlot.isSelected ? 3 : 0
                        radius: cardSlot.isSelected ? (Theme.radiusMd - 2) : Theme.radiusMd
                        clip: true
                        color: (cardSlot.modelData.kind === "solid" || cardSlot.modelData.kind === "import")
                            ? Theme.wallpaperBlack
                            : Theme.surfaceRecessed

                        Image {
                            visible: cardSlot.modelData.kind === "image"
                            anchors.fill: parent
                            source: cardSlot.modelData.kind === "image" ? cardSlot.modelData.url : ""
                            sourceSize: Qt.size(304, 184)
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                        }

                        Rectangle {
                            visible: cardSlot.modelData.kind === "import"
                            anchors.centerIn: parent
                            width: 36
                            height: 36
                            radius: 18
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

                    MouseArea {
                        id: cardMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            stripHost.forceActiveFocus();
                            if (cardSlot.modelData.kind === "import") {
                                root.selectedIndex = cardSlot.index;
                                WallpaperService.importFromDialog();
                                return;
                            }
                            if (cardSlot.isSelected) {
                                root.commitCurrent();
                            } else {
                                root.selectIndex(cardSlot.index, true);
                            }
                        }
                        onDoubleClicked: {
                            root.selectedIndex = cardSlot.index;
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
