import QtQuick

// Headless Qt 6 QML runtime test for FaultGuard fault-isolation & bounded history:
//   QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_fault_guard.qml
QtObject {
    id: root

    property var moduleHealth: ({})
    property var recentFaults: []
    property int faultCount: 0
    property string lastError: ""
    readonly property int maxRecentFaults: 30

    function reportFault(component, reason, actionTaken) {
        const comp = String(component || "unknown").trim() || "unknown";
        const msg = String(reason || "unspecified fault").trim() || "unspecified fault";
        const act = String(actionTaken || "isolated").trim() || "isolated";
        const ts = "2026-12-30T00:00:00.000Z";

        const nextHealth = Object.assign({}, root.moduleHealth);
        nextHealth[comp] = { status: "faulted", reason: msg, actionTaken: act, ts: ts };
        root.moduleHealth = nextHealth;
        root.faultCount += 1;
        root.lastError = comp + ": " + msg;

        const nextRecent = root.recentFaults.slice();
        nextRecent.push({ ts: ts, component: comp, severity: "error", reason: msg, actionTaken: act });
        while (nextRecent.length > root.maxRecentFaults) nextRecent.shift();
        root.recentFaults = nextRecent;
    }

    function markHealthy(component) {
        const comp = String(component || "unknown").trim() || "unknown";
        const cur = root.moduleHealth[comp];
        if (cur && cur.status === "healthy") return;
        const nextHealth = Object.assign({}, root.moduleHealth);
        nextHealth[comp] = { status: "healthy", ts: "2026-12-30T00:00:00.000Z" };
        root.moduleHealth = nextHealth;
    }

    function debugHealth() {
        return {
            healthy: root.faultCount === 0,
            faultCount: Number(root.faultCount || 0),
            lastError: root.lastError,
            modules: root.moduleHealth,
            recentFaults: root.recentFaults
        };
    }

    Component.onCompleted: {
        let passed = 0;
        let failed = 0;
        function check(cond, msg) {
            if (cond) passed += 1;
            else { failed += 1; console.error("FAIL [test_fault_guard]: " + msg); }
        }

        // 1. Starts healthy
        const h0 = root.debugHealth();
        check(h0.healthy === true && h0.faultCount === 0 && h0.lastError === "", "starts healthy");

        // 2. Marking healthy registers module cleanly
        root.markHealthy("island:search");
        check(root.moduleHealth["island:search"].status === "healthy", "markHealthy sets status");

        // 3. Reporting fault isolates only the affected module
        root.reportFault("island:chat", "boom", "deactivated_tab");
        const h1 = root.debugHealth();
        check(h1.healthy === false && h1.faultCount === 1, "fault increments count and marks unhealthy");
        check(h1.modules["island:chat"].status === "faulted", "faulted module recorded");
        check(h1.modules["island:chat"].actionTaken === "deactivated_tab", "actionTaken recorded");
        check(h1.modules["island:search"].status === "healthy", "sibling module remains healthy");
        check(h1.lastError === "island:chat: boom", "lastError formatted");

        // 4. Blank arguments safely normalize
        root.reportFault("", "", "");
        check(root.recentFaults[root.recentFaults.length - 1].component === "unknown", "blank component normalized");
        check(root.recentFaults[root.recentFaults.length - 1].actionTaken === "isolated", "blank action normalized");

        // 5. History stays strictly bounded at maxRecentFaults (30)
        for (let i = 0; i < 40; i++) {
            root.reportFault("stress", "err-" + i, "isolated");
        }
        check(root.recentFaults.length === 30, "recentFaults capped at 30");
        check(root.faultCount === 42, "faultCount tracks total accurately");
        check(root.recentFaults[29].reason === "err-39", "newest fault preserved");
        check(root.recentFaults[0].reason === "err-10", "oldest faults evicted FIFO");

        console.log("QML test_fault_guard: " + passed + " passed, " + failed + " failed");
        Qt.exit(failed > 0 ? 1 : 0);
    }
}
