pragma Singleton

import QtQuick
import Quickshell

// Shared state machine for the single-pill morphing Center NOVA Island
Singleton {
    id: root

    property bool open: false
    property bool settingsOpen: false
    property bool overviewOpen: false
    property double _lastOverviewToggleMs: 0
    property string settingsPage: "api" // "api" | "voice" | "system" | "agents" | "memory" | "shortcuts" | "diagnostics"

    property string settingsSubPage: ""
    property int settingsNavSerial: 0

    function openSettings(page, subPage) {
        if (page && String(page).trim().length > 0) {
            root.settingsPage = String(page).trim().toLowerCase();
        }
        root.settingsSubPage = (subPage !== undefined && subPage !== null) ? String(subPage).trim().toLowerCase() : "";
        root.settingsNavSerial += 1;
        root.overviewOpen = false;
        WallpaperService.closePicker();
        root.close();
        root.settingsOpen = true;
    }

    function closeSettings() {
        root.settingsOpen = false;
    }

    function openOverview() {
        root.close();
        root.closeSettings();
        WallpaperService.closePicker();
        root.overviewOpen = true;
    }

    function closeOverview() {
        root.overviewOpen = false;
    }

    function toggleOverview() {
        const now = Date.now();
        if (now - root._lastOverviewToggleMs < 220) return;
        root._lastOverviewToggleMs = now;
        if (root.overviewOpen) root.closeOverview();
        else root.openOverview();
    }

    readonly property string mode: open ? "expanded" : "idle"
    readonly property bool interactive: open
    readonly property var tabOrder: ["search", "agents", "chat", "system", "apps", "focus", "clip"]
    property string navZone: "main" // "main" | "sub" | "content"
    property string activeTab: "search"
    property string systemSubTab: "controls" // "controls" | "notifs"
    property bool highlightPower: false
    property string initialQuery: ""
    property int openSerial: 0
    property string monitorFocusMetric: ""
    property string monitorFilterText: ""
    property string monitorRange: "3m"
    property var monitorCommandQueue: []
    readonly property bool hasPendingMonitorCommand: monitorCommandQueue.length > 0
    property int monitorCommandSerial: 0

    function enqueueMonitorCommand(cmd) {
        if (!cmd || typeof cmd !== "object") return;
        const next = monitorCommandQueue.slice();
        next.push(cmd);
        monitorCommandQueue = next;
        monitorCommandSerial += 1;
    }
    property var calendarCommandQueue: []
    readonly property bool hasPendingCalendarCommand: calendarCommandQueue.length > 0
    property int calendarCommandSerial: 0
    property string calendarViewMode: "today"
    property string calendarSelectedDate: ""
    property string systemPanelTarget: ""
    property int systemPanelCommandSerial: 0
    property string clipFilterTarget: "all"
    property string clipQueryTarget: ""
    property int clipCommandSerial: 0

    function enqueueCalendarCommand(cmd) {
        if (!cmd || typeof cmd !== "object") return;
        const next = calendarCommandQueue.slice();
        next.push(cmd);
        calendarCommandQueue = next;
        calendarCommandSerial += 1;
    }

    // Transient non-focus-stealing pill morphs (workspace | volume | brightness | layout)
    property bool _ready: false
    readonly property bool ready: _ready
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
            if (!root.transientHovered) {
                root.transientKind = "";
            }
        }
    }

    Timer {
        id: transientLeaveGrace
        interval: 350
        repeat: false
        onTriggered: {
            if (!root.transientHovered && !transientTimer.running) {
                root.transientKind = "";
            }
        }
    }

    onTransientHoveredChanged: {
        if (!root.transientHovered && root.transientKind.length > 0 && !transientTimer.running) {
            transientLeaveGrace.restart();
        }
    }

    function showTransient(kind, durationMs) {
        if (!root._ready || root.open || root.fullscreenSuppressed || !kind) return;
        transientLeaveGrace.stop();
        root.transientKind = kind;
        transientTimer.interval = durationMs || 1450;
        transientTimer.restart();
    }

    function clearTransient() {
        root.transientKind = "";
        transientTimer.stop();
        transientLeaveGrace.stop();
    }

    function hasSubTabs(tabName) {
        return tabName === "agents"
            || tabName === "chat"
            || tabName === "focus"
            || tabName === "clip";
    }

    function resolveTarget(rawTarget) {
        const t = String(rawTarget || "search").trim().toLowerCase();
        if (t === "windows") return { tab: "search", systemSubTab: "controls", query: "@", highlightPower: false, navZone: "content" };
        if (t === "system")  return { tab: "system", systemSubTab: "controls", query: "",  highlightPower: false, navZone: "main" };
        if (t === "notifs")  return { tab: "system", systemSubTab: "notifs",   query: "",  highlightPower: false, navZone: "main" };
        if (t === "power")   return { tab: "system", systemSubTab: "controls", query: "",  highlightPower: true,  navZone: "main" };
        if (t === "apps" || t === "tasks")  return { tab: "apps", systemSubTab: "controls", query: "", highlightPower: false, navZone: "main" };
        if (t === "clip" || t === "shelf")  return { tab: "clip", systemSubTab: "controls", query: "", highlightPower: false, navZone: "content" };
        if (root.tabOrder.indexOf(t) !== -1) {
            return { tab: t, systemSubTab: "controls", query: "", highlightPower: false, navZone: "content" };
        }
        return { tab: "search", systemSubTab: "controls", query: "", highlightPower: false, navZone: "content" };
    }

    function _applyResolved(spec) {
        root.activeTab = spec.tab;
        if (spec.tab === "system") root.systemSubTab = spec.systemSubTab;
        root.highlightPower = spec.highlightPower;
        root.initialQuery = spec.query;
        root.navZone = spec.navZone;
        root.questionFocused = false;
        root.overviewOpen = false;
        WallpaperService.closePicker();
        root.open = true;
        root.clearTransient();
        root.openSerial += 1;
    }

    function stepMainTab(delta) {
        let idx = tabOrder.indexOf(activeTab);
        if (idx < 0) idx = 0;
        const len = tabOrder.length;
        const nextIdx = ((idx + delta) % len + len) % len;
        switchTab(tabOrder[nextIdx]);
    }

    function openMode(target) {
        _applyResolved(resolveTarget(target));
    }

    function toggleMode(target) {
        const spec = resolveTarget(target);
        if (open && activeTab === spec.tab) {
            if (spec.tab === "search" && initialQuery === spec.query) { close(); return; }
            if (spec.tab === "system" && systemSubTab === spec.systemSubTab && highlightPower === spec.highlightPower) { close(); return; }
            if (spec.tab !== "search" && spec.tab !== "system") { close(); return; }
        }
        _applyResolved(spec);
    }

    function switchTab(tabName) {
        if (!tabName) return;
        const spec = resolveTarget(tabName);
        _applyResolved(spec);
    }

    function selectTabIndex(idx) {
        if (idx >= 0 && idx < tabOrder.length) switchTab(tabOrder[idx]);
    }

    function close() {
        highlightPower = false;
        navZone = "main";
        questionFocused = false;
        open = false;
    }
}
