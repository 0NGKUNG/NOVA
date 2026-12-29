import QtQuick

// Headless Qt 6 QML delegate-lifecycle test for animated { uid, leaving } ListModel password dots:
//   QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_lock_dots.qml
// Proves:
//   - Typing 5 chars creates exactly 5 dot delegates (0 rebuilds/flicker).
//   - Backspacing 2 marks activeDotCount === 3 immediately and prunes exactly 2 after exit animation.
//   - Rapid backspace + re-type during exit animation prunes only the leaving dot.
//   - Clearing animates out and removes all dots cleanly.
Item {
    id: root
    width: 284
    height: 44

    property int createdCount: 0
    property int destroyedCount: 0
    property int _nextDotId: 1
    property int failures: 0
    property int passed: 0

    ListModel {
        id: dotsModel
    }

    function activeDotCount() {
        let count = 0;
        for (let i = 0; i < dotsModel.count; i++) {
            if (!dotsModel.get(i).leaving) count += 1;
        }
        return count;
    }

    function pruneDot(targetUid) {
        for (let i = 0; i < dotsModel.count; i++) {
            const row = dotsModel.get(i);
            if (row.uid === targetUid && row.leaving) {
                dotsModel.remove(i);
                return;
            }
        }
    }

    function syncDots(targetLen) {
        const want = Math.min(20, Math.max(0, targetLen));
        let active = root.activeDotCount();
        while (active < want) {
            dotsModel.append({ uid: root._nextDotId, leaving: false });
            root._nextDotId += 1;
            active += 1;
        }
        for (let i = dotsModel.count - 1; i >= 0 && active > want; i--) {
            if (!dotsModel.get(i).leaving) {
                dotsModel.setProperty(i, "leaving", true);
                active -= 1;
            }
        }
    }

    function check(cond, msg) {
        if (cond) root.passed += 1;
        else { root.failures += 1; console.error("FAIL [test_lock_dots]: " + msg); }
    }

    Row {
        anchors.centerIn: parent
        spacing: 0

        Repeater {
            model: dotsModel
            delegate: Item {
                id: dotSlot
                required property int uid
                required property bool leaving
                width: 0
                height: 18
                property real dotY: 5

                Component.onCompleted: {
                    root.createdCount += 1;
                    if (!leaving) dotIn.start();
                }
                Component.onDestruction: root.destroyedCount += 1

                onLeavingChanged: {
                    if (leaving) {
                        dotIn.stop();
                        dotOut.restart();
                    }
                }

                Rectangle {
                    id: pwdDot
                    anchors.centerIn: parent
                    width: 7
                    height: 7
                    radius: 4
                    scale: 0.0
                    opacity: 0.0
                    transform: Translate { y: dotSlot.dotY }
                }

                ParallelAnimation {
                    id: dotIn
                    NumberAnimation { target: dotSlot; property: "width"; from: 0; to: 14; duration: 140 }
                    NumberAnimation { target: dotSlot; property: "dotY"; from: 5; to: 0; duration: 150 }
                    NumberAnimation { target: pwdDot; property: "opacity"; from: 0.0; to: 1.0; duration: 110 }
                    SequentialAnimation {
                        NumberAnimation { target: pwdDot; property: "scale"; from: 0.0; to: 1.18; duration: 95 }
                        NumberAnimation { target: pwdDot; property: "scale"; to: 1.0; duration: 75 }
                    }
                }

                ParallelAnimation {
                    id: dotOut
                    onStopped: {
                        if (dotSlot.leaving) root.pruneDot(dotSlot.uid);
                    }
                    NumberAnimation { target: dotSlot; property: "width"; to: 0; duration: 120 }
                    NumberAnimation { target: dotSlot; property: "dotY"; to: 5; duration: 120 }
                    NumberAnimation { target: pwdDot; property: "scale"; to: 0.0; duration: 110 }
                    NumberAnimation { target: pwdDot; property: "opacity"; to: 0.0; duration: 95 }
                }
            }
        }
    }

    property int step: 0
    Timer {
        id: stepTimer
        interval: 25
        running: true
        repeat: true
        onTriggered: {
            root.step += 1;
            if (root.step <= 5) {
                root.syncDots(root.step);
                root.check(dotsModel.count === root.step, "step " + root.step + " count=" + dotsModel.count);
                root.check(root.activeDotCount() === root.step, "step " + root.step + " active=" + root.activeDotCount());
                root.check(root.createdCount === root.step, "step " + root.step + " created=" + root.createdCount);
                root.check(root.destroyedCount === 0, "step " + root.step + " destroyed=" + root.destroyedCount);
            } else if (root.step === 6) {
                root.syncDots(3);
                root.check(root.activeDotCount() === 3, "backspace 5->3 immediate active=" + root.activeDotCount());
                root.check(dotsModel.count === 5, "backspace 5->3 keeps leaving dots alive count=" + dotsModel.count);
                root.check(root.destroyedCount === 0, "backspace 5->3 not yet destroyed=" + root.destroyedCount);
                stepTimer.interval = 240;
            } else if (root.step === 7) {
                root.check(dotsModel.count === 3, "after exit 5->3 count=" + dotsModel.count);
                root.check(root.activeDotCount() === 3, "after exit 5->3 active=" + root.activeDotCount());
                root.check(root.destroyedCount === 2, "after exit 5->3 destroyed=" + root.destroyedCount);
                root.check(root.createdCount === 5, "after exit 5->3 created=" + root.createdCount);
                // Rapid backspace + immediate re-type while leaving dot is exiting
                root.syncDots(2);
                root.syncDots(3);
                root.check(root.activeDotCount() === 3, "rapid 3->2->3 active=" + root.activeDotCount());
                root.check(dotsModel.count === 4, "rapid 3->2->3 includes 1 leaving count=" + dotsModel.count);
                root.check(root.createdCount === 6, "rapid 3->2->3 created=" + root.createdCount);
            } else if (root.step === 8) {
                root.check(dotsModel.count === 3, "after rapid exit count=" + dotsModel.count);
                root.check(root.activeDotCount() === 3, "after rapid exit active=" + root.activeDotCount());
                root.check(root.destroyedCount === 3, "after rapid exit destroyed=" + root.destroyedCount);
                root.check(root.createdCount === 6, "after rapid exit created=" + root.createdCount);
                root.syncDots(0);
                root.check(root.activeDotCount() === 0, "clear immediate active=" + root.activeDotCount());
                root.check(dotsModel.count === 3, "clear keeps leaving dots alive count=" + dotsModel.count);
            } else if (root.step === 9) {
                root.check(dotsModel.count === 0, "clear final count=" + dotsModel.count);
                root.check(root.activeDotCount() === 0, "clear final active=" + root.activeDotCount());
                root.check(root.destroyedCount === 6, "clear final destroyed=" + root.destroyedCount);
                root.check(root.createdCount === 6, "clear final created=" + root.createdCount);
                console.log("QML test_lock_dots: " + root.passed + " passed, " + root.failures + " failed");
                Qt.exit(root.failures > 0 ? 1 : 0);
            }
        }
    }
}
