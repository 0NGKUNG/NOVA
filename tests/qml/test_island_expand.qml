import QtQuick

// Headless Qt 6 QML runtime regression test for NovaIsland first-expand reveal:
//   QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_island_expand.qml
// Verifies the guarded Repeater.itemAt() bindings, immediate cold-start expand
// on "search", rapid close/reopen epoch safety, and all 7 tabs reaching Ready.
Item {
    id: root
    width: 620
    height: 428

    property bool expanded: false
    property string activeTab: "search"
    property string displayedTab: "search"
    property bool pendingExpandReveal: false
    property bool revealLeadElapsed: false
    property int _expandEpoch: 0
    property int safetyFiredCount: 0
    property int failures: 0
    property int passed: 0
    property int phase: 0

    readonly property var tabMeta: [
        { id: "search" }, { id: "agents" }, { id: "chat" },
        { id: "system" }, { id: "apps" }, { id: "focus" }, { id: "clip" }
    ]

    function tabIndexFor(tabId) {
        for (let i = 0; i < tabMeta.length; i++) if (tabMeta[i].id === tabId) return i;
        return 0;
    }
    function loaderForTab(tabId) {
        const idx = tabIndexFor(tabId);
        return (tabSlots.count > idx && idx >= 0) ? tabSlots.itemAt(idx) : null;
    }

    readonly property int activeTabIndex: tabIndexFor(root.activeTab)
    readonly property var activeLoader: (tabSlots.count > activeTabIndex && activeTabIndex >= 0) ? tabSlots.itemAt(activeTabIndex) : null
    readonly property var displayedLoader: {
        const idx = tabIndexFor(root.displayedTab);
        return (tabSlots.count > idx && idx >= 0) ? tabSlots.itemAt(idx) : null;
    }
    readonly property var sizingLoader: {
        const idx = tabIndexFor(root.expanded ? root.activeTab : root.displayedTab);
        return (tabSlots.count > idx && idx >= 0) ? tabSlots.itemAt(idx) : null;
    }

    function check(cond, msg) {
        if (cond) {
            root.passed += 1;
        } else {
            root.failures += 1;
            console.error("FAIL [test_island_expand]: " + msg);
        }
    }

    function tryStartExpandReveal() {
        const cur = root.loaderForTab(root.activeTab);
        if (root.expanded && root.pendingExpandReveal && root.revealLeadElapsed && cur && cur.status === Loader.Ready && cur.slotTab === root.activeTab) {
            revealSafetyTimer.stop();
            root.pendingExpandReveal = false;
            root.displayedTab = root.activeTab;
            const epoch = root._expandEpoch;
            Qt.callLater(() => {
                if (!root.expanded || root._expandEpoch !== epoch) return;
                expandedEnterAnim.restart();
            });
        }
    }

    Timer {
        id: revealLeadTimer
        interval: 25
        onTriggered: {
            root.revealLeadElapsed = true;
            root.tryStartExpandReveal();
        }
    }

    Timer {
        id: revealSafetyTimer
        interval: 650
        repeat: false
        onTriggered: {
            if (!root.expanded || !root.pendingExpandReveal) return;
            root.safetyFiredCount += 1;
            root.pendingExpandReveal = false;
            root.displayedTab = root.activeTab;
            expandedEnterAnim.restart();
        }
    }

    Item {
        id: expandedBody
        anchors.fill: parent
        opacity: 0.0
        visible: root.expanded || opacity > 0.01

        NumberAnimation { id: expandedEnterAnim; target: expandedBody; property: "opacity"; from: 0.0; to: 1.0; duration: 160 }
        NumberAnimation { id: expandedExitAnim; target: expandedBody; property: "opacity"; to: 0.0; duration: 60 }

        function startExpandContent() {
            root._expandEpoch += 1;
            revealLeadTimer.stop();
            expandedExitAnim.stop();
            expandedEnterAnim.stop();
            expandedBody.opacity = 0.0;
            root.displayedTab = root.activeTab;
            root.pendingExpandReveal = true;
            root.revealLeadElapsed = false;
            const targetLoader = root.loaderForTab(root.activeTab);
            if (targetLoader && !targetLoader.active) targetLoader.active = true;
            revealLeadTimer.restart();
            revealSafetyTimer.restart();
            root.tryStartExpandReveal();
        }

        Connections {
            target: root
            function onExpandedChanged() {
                if (root.expanded) {
                    expandedBody.startExpandContent();
                } else {
                    root._expandEpoch += 1;
                    revealLeadTimer.stop();
                    revealSafetyTimer.stop();
                    expandedEnterAnim.stop();
                    root.pendingExpandReveal = false;
                    expandedExitAnim.start();
                }
            }
        }

        Repeater {
            id: tabSlots
            model: root.tabMeta

            delegate: Loader {
                required property var modelData
                readonly property string slotTab: modelData.id
                readonly property bool isDisplayed: root.displayedTab === slotTab && status === Loader.Ready
                sourceComponent: Rectangle { width: 620; height: 398 }
                asynchronous: !(root.expanded && slotTab === root.activeTab)
                active: false
                opacity: isDisplayed ? 1.0 : 0.0
                visible: active && opacity > 0.01

                onStatusChanged: {
                    if (status === Loader.Ready && slotTab === root.activeTab && root.pendingExpandReveal) {
                        root.tryStartExpandReveal();
                    }
                }
            }
        }
    }

    Timer {
        id: seq
        interval: 10
        running: true
        repeat: false
        onTriggered: {
            if (root.phase === 0) {
                // Case 1: Immediate cold-start first expand on "search" before prewarm
                root.expanded = true;
                root.phase = 1;
                seq.interval = 280;
                seq.start();
            } else if (root.phase === 1) {
                const l = root.activeLoader;
                root.check(l !== null, "cold search activeLoader must not be null");
                root.check(root.displayedLoader !== null, "cold search displayedLoader must not be null");
                root.check(root.sizingLoader !== null, "cold search sizingLoader must not be null");
                root.check(l !== null && l.status === Loader.Ready, "cold search loader must be Ready");
                root.check(l !== null && l.visible === true, "cold search loader must be visible");
                root.check(expandedBody.opacity >= 0.99, "cold search expandedBody.opacity=" + expandedBody.opacity);
                root.check(root.safetyFiredCount === 0, "cold search must not hit 650ms safety timer");
                // Case 2: Close & rapid reopen mid-animation
                root.expanded = false;
                root.phase = 2;
                seq.interval = 30;
                seq.start();
            } else if (root.phase === 2) {
                root.expanded = true;
                root.phase = 3;
                seq.interval = 260;
                seq.start();
            } else if (root.phase === 3) {
                root.check(expandedBody.opacity >= 0.99, "rapid reopen 1 opacity=" + expandedBody.opacity);
                root.check(root.safetyFiredCount === 0, "rapid reopen 1 must not hit safety timer");
                root.expanded = false;
                root.phase = 4;
                seq.interval = 40;
                seq.start();
            } else if (root.phase === 4) {
                root.expanded = true;
                root.phase = 5;
                seq.interval = 260;
                seq.start();
            } else if (root.phase === 5) {
                root.check(expandedBody.opacity >= 0.99, "rapid reopen 2 opacity=" + expandedBody.opacity);
                root.check(root.safetyFiredCount === 0, "rapid reopen 2 must not hit safety timer");
                // Case 3: Sweep all 7 tabs
                root.phase = 10;
                seq.interval = 20;
                seq.start();
            } else if (root.phase >= 10 && root.phase < 17) {
                const idx = root.phase - 10;
                const tid = root.tabMeta[idx].id;
                root.activeTab = tid;
                root.displayedTab = tid;
                const tl = root.loaderForTab(tid);
                if (tl && !tl.active) tl.active = true;
                root.phase = 20 + idx;
                seq.interval = 60;
                seq.start();
            } else if (root.phase >= 20 && root.phase < 27) {
                const idx = root.phase - 20;
                const tid = root.tabMeta[idx].id;
                const tl = root.activeLoader;
                root.check(tl !== null && tl.slotTab === tid, "tab " + tid + " activeLoader mismatch");
                root.check(tl !== null && tl.status === Loader.Ready, "tab " + tid + " not Ready");
                root.check(tl !== null && tl.visible === true, "tab " + tid + " not visible");
                if (idx === 6) {
                    console.log("QML test_island_expand: " + root.passed + " passed, " + root.failures + " failed");
                    Qt.exit(root.failures > 0 ? 1 : 0);
                } else {
                    root.phase = 10 + idx + 1;
                    seq.interval = 10;
                    seq.start();
                }
            }
        }
    }
}
