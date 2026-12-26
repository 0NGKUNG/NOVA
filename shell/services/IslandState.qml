pragma Singleton

import QtQuick
import Quickshell

// Shared state for the single-pill morphing Center NOVA Island
Singleton {
    id: root

    property bool open: false
    property string mode: "idle" // "idle" | "expanded"
    readonly property bool interactive: open
    readonly property var tabOrder: ["search", "agents", "chat", "system", "apps", "focus", "clip"]
    property string navZone: "main" // "main" | "sub" | "content"
    property string activeTab: "search" // "search" | "agents" | "chat" | "system" | "apps" | "focus" | "clip"
    property string systemSubTab: "controls" // "controls" | "notifs"
    property bool highlightPower: false
    property string initialQuery: ""
    property int openSerial: 0

    // Transient non-focus-stealing pill morphs (workspace | volume | brightness | layout)
    property bool _ready: false
    property string transientKind: ""
    property bool transientHovered: false
    property bool fullscreenSuppressed: false
    property bool questionFocused: false
    property int questionFocusSerial: 0

    Timer {
        id: startupGuard
        interval: 1200
        running: true
        onTriggered: root._ready = true
    }

    Timer {
        id: transientTimer
        interval: 1450
        onTriggered: {
            if (root.transientHovered) {
                transientTimer.restart();
            } else {
                root.transientKind = "";
            }
        }
    }

    function showTransient(kind, durationMs) {
        if (!root._ready || root.open || root.fullscreenSuppressed || !kind) return;
        root.transientKind = kind;
        transientTimer.interval = durationMs || 1450;
        transientTimer.restart();
    }

    function clearTransient() {
        root.transientKind = "";
        transientTimer.stop();
    }

    function hasSubTabs(tabName) {
        return tabName === "agents"
            || tabName === "chat"
            || tabName === "apps"
            || tabName === "focus"
            || tabName === "clip";
    }

    function stepMainTab(delta) {
        let idx = tabOrder.indexOf(activeTab);
        if (idx < 0) idx = 0;
        const len = tabOrder.length;
        const nextIdx = ((idx + delta) % len + len) % len;
        const nextTab = tabOrder[nextIdx];
        activeTab = nextTab;
        navZone = "main";
        highlightPower = false;
        initialQuery = "";
        questionFocused = false;
        mode = "expanded";
        open = true;
        openSerial += 1;
        clearTransient();
    }

    function openMode(target) {
        const t = target || "search";
        if (t === "windows") {
            activeTab = "search";
            initialQuery = "@";
            highlightPower = false;
            navZone = "content";
        } else if (t === "system") {
            activeTab = "system";
            systemSubTab = "controls";
            highlightPower = false;
            initialQuery = "";
            navZone = "main";
        } else if (t === "notifs") {
            activeTab = "system";
            systemSubTab = "notifs";
            highlightPower = false;
            initialQuery = "";
            navZone = "main";
        } else if (t === "power") {
            activeTab = "system";
            systemSubTab = "controls";
            highlightPower = true;
            initialQuery = "";
            navZone = "main";
        } else if (t === "apps" || t === "tasks") {
            activeTab = "apps";
            highlightPower = false;
            initialQuery = "";
            navZone = "main";
        } else if (t === "clip" || t === "shelf") {
            activeTab = "clip";
            highlightPower = false;
            initialQuery = "";
            navZone = "content";
        } else if (t === "agents" || t === "chat" || t === "focus" || t === "search") {
            activeTab = t;
            highlightPower = false;
            initialQuery = "";
            navZone = "content";
        } else {
            activeTab = "search";
            highlightPower = false;
            initialQuery = "";
            navZone = "content";
        }
        questionFocused = false;
        mode = "expanded";
        open = true;
        clearTransient();
        openSerial += 1;
    }

    function toggleMode(target) {
        const t = target || "search";
        if (open) {
            if (t === "windows" && activeTab === "search" && initialQuery === "@") { close(); return; }
            if (t === "search" && activeTab === "search" && initialQuery === "") { close(); return; }
            if (t === "notifs" && activeTab === "system" && systemSubTab === "notifs") { close(); return; }
            if (t === "power" && activeTab === "system" && systemSubTab === "controls" && highlightPower) { close(); return; }
            if (t === "system" && activeTab === "system" && systemSubTab === "controls" && !highlightPower) { close(); return; }
            if (t === "apps" || t === "tasks") { if (activeTab === "apps") { close(); return; } }
            if ((t === "clip" || t === "shelf") && activeTab === "clip") { close(); return; }
            if (t === activeTab && (t === "agents" || t === "chat" || t === "focus")) { close(); return; }
        }
        openMode(t);
    }

    function switchTab(tabName) {
        if (!tabName) return;
        const normalized = (tabName === "shelf") ? "clip" : ((tabName === "tasks") ? "apps" : tabName);
        activeTab = normalized;
        highlightPower = false;
        if (normalized === "search") {
            initialQuery = "";
        } else if (normalized === "system") {
            systemSubTab = "controls";
        }
        navZone = (normalized === "system" || normalized === "apps") ? "main" : "content";
        questionFocused = false;
        mode = "expanded";
        open = true;
        clearTransient();
        openSerial += 1;
    }

    function selectTabIndex(idx) {
        if (idx >= 0 && idx < tabOrder.length) switchTab(tabOrder[idx]);
    }

    function close() {
        mode = "idle";
        highlightPower = false;
        navZone = "main";
        questionFocused = false;
        open = false;
    }
}
