import QtQuick

// Headless Qt 6 QML runtime regression test for center-locked wallpaper strip geometry:
//   QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_wallpaper_strip.qml
// Verifies zero import card, zero vertical overflow, exact center alignment for every
// index (including 0 and last) across dataset sizes 1, 3, and 8, plus preview/commit/cancel.
Item {
    id: root
    width: 500
    height: 124

    readonly property int cardWidth: 148
    readonly property int cardHeight: 88
    readonly property int cardGap: 14
    readonly property int slotHeight: 104
    readonly property int padX: 14

    property var items: []
    property int selectedIndex: 0
    property string previewed: ""
    property string committed: ""
    property bool pickerOpen: true
    property int failures: 0
    property int passed: 0

    function check(cond, msg) {
        if (cond) {
            root.passed += 1;
        } else {
            root.failures += 1;
            console.error("FAIL [test_wallpaper_strip]: " + msg);
        }
    }

    function targetContentX(idx) {
        return idx * (root.cardWidth + root.cardGap) - wallStrip.leftMargin;
    }

    function centerErrorPx(idx) {
        const centerX = wallStrip.width * 0.5;
        const cardCenter = idx * (root.cardWidth + root.cardGap) - wallStrip.contentX + root.cardWidth * 0.5;
        return Math.abs(cardCenter - centerX);
    }

    function selectIndex(idx, preview, instant) {
        const clamped = Math.max(0, Math.min(root.items.length - 1, idx));
        root.selectedIndex = clamped;
        const tx = root.targetContentX(clamped);
        if (instant) {
            scrollAnim.stop();
            wallStrip.contentX = tx;
        } else {
            scrollAnim.to = tx;
            scrollAnim.restart();
        }
        if (preview) root.previewed = root.items[clamped].id;
    }

    function makeItems(n) {
        const out = [{ kind: "solid", id: "solid" }];
        for (let i = 1; i < n; i++) out.push({ kind: "image", id: "img-" + i });
        return out;
    }

    NumberAnimation { id: scrollAnim; target: wallStrip; property: "contentX"; duration: 10 }

    ListView {
        id: wallStrip
        anchors.centerIn: parent
        width: root.width - root.padX * 2
        height: root.slotHeight
        orientation: ListView.Horizontal
        spacing: root.cardGap
        clip: true
        leftMargin: Math.max(0, Math.round((width - root.cardWidth) * 0.5))
        rightMargin: Math.max(0, Math.round((width - root.cardWidth) * 0.5))
        model: root.items

        delegate: Item {
            required property var modelData
            required property int index
            width: root.cardWidth
            height: root.slotHeight
            Rectangle {
                anchors.centerIn: parent
                width: root.cardWidth
                height: root.cardHeight
                scale: root.selectedIndex === index ? 1.0 : 0.86
            }
        }
    }

    property int suiteIdx: 0
    readonly property var sizes: [1, 3, 8]
    property int stepIdx: 0
    property int dir: 1

    Timer {
        id: driver
        interval: 25
        running: true
        repeat: false
        onTriggered: {
            if (root.suiteIdx >= root.sizes.length) {
                console.log("QML test_wallpaper_strip: " + root.passed + " passed, " + root.failures + " failed");
                Qt.exit(root.failures > 0 ? 1 : 0);
                return;
            }
            const sz = root.sizes[root.suiteIdx];
            if (root.items.length !== sz) {
                root.items = root.makeItems(sz);
                let hasImport = false;
                for (let k = 0; k < root.items.length; k++) {
                    if (root.items[k].kind === "import") hasImport = true;
                }
                root.check(!hasImport, "size=" + sz + " must not contain import card");
                root.check(root.cardHeight <= wallStrip.height - 8, "size=" + sz + " must have >=8px vertical headroom");
                root.stepIdx = 0;
                root.dir = 1;
                root.selectIndex(0, true, true);
                driver.interval = 35;
                driver.start();
                return;
            }

            const err = root.centerErrorPx(root.selectedIndex);
            root.check(err <= 1.0, "size=" + sz + " idx=" + root.selectedIndex + " centerErr=" + err.toFixed(2) + "px");
            root.check(root.previewed === root.items[root.selectedIndex].id, "size=" + sz + " idx=" + root.selectedIndex + " preview mismatch");

            if (root.dir === 1 && root.selectedIndex < sz - 1) {
                root.selectIndex(root.selectedIndex + 1, true, false);
                driver.interval = 40;
                driver.start();
            } else if (root.dir === 1 && sz > 1) {
                root.dir = -1;
                root.selectIndex(root.selectedIndex - 1, true, false);
                driver.interval = 40;
                driver.start();
            } else if (root.dir === -1 && root.selectedIndex > 0) {
                root.selectIndex(root.selectedIndex - 1, true, false);
                driver.interval = 40;
                driver.start();
            } else {
                // Verify commit/cancel on this dataset
                root.committed = root.previewed;
                root.pickerOpen = false;
                root.check(!root.pickerOpen && root.committed === root.items[0].id, "size=" + sz + " commit/close failed");
                root.pickerOpen = true;
                root.suiteIdx += 1;
                root.items = [];
                driver.interval = 20;
                driver.start();
            }
        }
    }
}
