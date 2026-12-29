import QtQuick

// Headless Qt 6 QML delegate-lifecycle test for flicker-free ListModel password dots:
//   QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_lock_dots.qml
// Proves typing 5 chars creates exactly 5 dot delegates (0 rebuilds/flicker),
// backspacing 2 destroys exactly 2, and clearing removes all cleanly.
Item {
    id: root
    width: 284
    height: 44

    property int createdCount: 0
    property int destroyedCount: 0
    property int failures: 0
    property int passed: 0

    ListModel {
        id: dotsModel
    }

    function syncDots(targetLen) {
        const want = Math.min(20, Math.max(0, targetLen));
        while (dotsModel.count < want) dotsModel.append({});
        while (dotsModel.count > want) dotsModel.remove(dotsModel.count - 1);
    }

    function check(cond, msg) {
        if (cond) root.passed += 1;
        else { root.failures += 1; console.error("FAIL [test_lock_dots]: " + msg); }
    }

    Row {
        anchors.centerIn: parent
        spacing: 7

        Repeater {
            model: dotsModel
            delegate: Rectangle {
                width: 7
                height: 7
                radius: 4
                Component.onCompleted: root.createdCount += 1
                Component.onDestruction: root.destroyedCount += 1
            }
        }
    }

    property int step: 0
    Timer {
        interval: 20
        running: true
        repeat: true
        onTriggered: {
            root.step += 1;
            if (root.step <= 5) {
                root.syncDots(root.step);
                root.check(dotsModel.count === root.step, "step " + root.step + " count=" + dotsModel.count);
                root.check(root.createdCount === root.step, "step " + root.step + " created=" + root.createdCount + " (must equal step, zero rebuilds)");
                root.check(root.destroyedCount === 0, "step " + root.step + " destroyed=" + root.destroyedCount + " (must be 0 while typing)");
            } else if (root.step === 6) {
                root.syncDots(4);
                root.check(dotsModel.count === 4 && root.destroyedCount === 1 && root.createdCount === 5, "backspace 5->4");
            } else if (root.step === 7) {
                root.syncDots(3);
                root.check(dotsModel.count === 3 && root.destroyedCount === 2 && root.createdCount === 5, "backspace 4->3");
            } else if (root.step === 8) {
                root.syncDots(0);
                root.check(dotsModel.count === 0 && root.destroyedCount === 5 && root.createdCount === 5, "clear 3->0");
                console.log("QML test_lock_dots: " + root.passed + " passed, " + root.failures + " failed");
                Qt.exit(root.failures > 0 ? 1 : 0);
            }
        }
    }
}
