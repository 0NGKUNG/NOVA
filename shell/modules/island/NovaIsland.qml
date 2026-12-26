import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets
import "../../config"
import "../../services"
import "../bar"

// Single morphing NOVA Island pill — transforms in-place between Clock/Status, Live Toast, and 6 Tabs
Rectangle {
    id: root

    required property bool expanded
    property var panelWindow: null
    property int baseTop: Config.barMarginTop
    property int maxWidth: 1100

    property bool keepContentAlive: false
    readonly property bool isCollapsing: !root.expanded && root.keepContentAlive
    property string pendingInputText: ""
    property bool pendingExpandReveal: false
    property bool revealLeadElapsed: false
    readonly property real animSlowMo: 1.0

    readonly property var tabMeta: [
        { id: "search",   icon: "", label: "Search",   src: "SearchTab.qml" },
        { id: "agents",   icon: "󰚩", label: "Agent",    src: "AgentsTab.qml" },
        { id: "chat",     icon: "󰭹", label: "Chat",     src: "ChatTab.qml" },
        { id: "system",   icon: "󰒓", label: "System",   src: "SystemTab.qml" },
        { id: "apps",     icon: "󱂬", label: "Tasks",    src: "AppsTab.qml" },
        { id: "focus",    icon: "󱎫", label: "Focus",    src: "FocusTab.qml" },
        { id: "clip",     icon: "󰅍", label: "Clip",     src: "ClipboardTab.qml" }
    ]
    property string displayedTab: IslandState.activeTab
    property int lastTabIndex: 0
    property bool isTabSwitching: false
    readonly property var activeLoader: tabSlots.itemAt(activeTabIndex)
    readonly property int activeTabIndex: tabIndexFor(IslandState.activeTab)
    readonly property var displayedLoader: tabSlots.itemAt(tabIndexFor(root.displayedTab))

    function loaderForTab(tabId) {
        return tabSlots.itemAt(tabIndexFor(tabId));
    }

    function tabIndexFor(tabId) {
        for (let i = 0; i < tabMeta.length; i++) {
            if (tabMeta[i].id === tabId) return i;
        }
        return 0;
    }

    function tabSourceFor(tabId) {
        return tabMeta[tabIndexFor(tabId)].src;
    }

    Timer {
        id: tabSwitchSizingTimer
        interval: 260
        onTriggered: root.isTabSwitching = false
    }

    function switchToActiveTab(newTab) {
        const newIdx = tabIndexFor(newTab);
        root.lastTabIndex = newIdx;

        root.isTabSwitching = true;
        tabSwitchSizingTimer.restart();

        const targetLoader = root.loaderForTab(newTab);
        if (!targetLoader) return;

        if (!targetLoader.active) {
            targetLoader.active = true;
        }
        if (targetLoader.status === Loader.Ready) {
            // Instant swap — zero black screen or re-compilation
            root.displayedTab = newTab;
            Qt.callLater(() => root.handleSlotLoaded(targetLoader));
        }
        // If cold-loading for the first time, keep previous tab visible until target hits Loader.Ready!
    }

    function handleSlotLoaded(loaderRef) {
        if (loaderRef && loaderRef.item && "panelWindow" in loaderRef.item) {
            loaderRef.item.panelWindow = root.panelWindow;
        }
        if (!root.expanded || loaderRef !== root.activeLoader) return;
        if (IslandState.navZone === "content" && loaderRef.item && typeof loaderRef.item.focusContent === "function") {
            loaderRef.item.focusContent(root.pendingInputText);
            root.pendingInputText = "";
        } else {
            root.focusNavHost();
        }
    }

    function refocusActive() {
        if (!root.expanded) return;
        root.handleSlotLoaded(root.activeLoader);
    }

    function tryStartExpandReveal() {
        const cur = root.activeLoader;
        if (root.expanded && root.pendingExpandReveal && root.revealLeadElapsed && cur && cur.status === Loader.Ready && cur.slotTab === IslandState.activeTab) {
            revealSafetyTimer.stop();
            root.pendingExpandReveal = false;
            root.displayedTab = IslandState.activeTab;
            expandedEnterAnim.start();
            Qt.callLater(() => {
                if (root.expanded) root.handleSlotLoaded(root.activeLoader);
            });
        }
    }

    Timer {
        id: revealLeadTimer
        interval: Math.round(25 * root.animSlowMo)
        onTriggered: {
            root.revealLeadElapsed = true;
            root.tryStartExpandReveal();
        }
    }

    // Safety net: never leave expandedBody stuck invisible if Loader is slow or raced
    Timer {
        id: revealSafetyTimer
        interval: Math.round(260 * root.animSlowMo)
        repeat: false
        onTriggered: {
            if (!root.expanded || !root.pendingExpandReveal) return;
            const cur = root.activeLoader;
            if (cur && cur.status !== Loader.Ready) {
                console.warn("[NOVA] Expand reveal fallback — tab status:", IslandState.activeTab, cur.status);
            }
            root.pendingExpandReveal = false;
            if (cur && cur.status === Loader.Ready) {
                root.displayedTab = IslandState.activeTab;
            }
            expandedEnterAnim.start();
            Qt.callLater(() => {
                if (root.expanded) root.handleSlotLoaded(root.activeLoader);
            });
        }
    }

    // Gently pre-warm the heaviest tab (System) once after startup so even the first open has 0ms reload lag
    Timer {
        id: prewarmTimer
        interval: 1200
        running: true
        repeat: false
        onTriggered: {
            const sysLoader = root.loaderForTab("system");
            if (!root.expanded && sysLoader && !sysLoader.active) {
                sysLoader.active = true;
            }
        }
    }

    function focusNavHost() {
        Qt.callLater(() => {
            if (root.expanded && IslandState.navZone !== "content") {
                navKeyHost.forceActiveFocus();
            }
        });
    }

    function enterContent(initialText) {
        IslandState.navZone = "content";
        const ch = initialText || "";
        if (activeLoader && activeLoader.status === Loader.Ready
            && activeLoader.item
            && typeof activeLoader.item.focusContent === "function") {
            activeLoader.item.focusContent(ch);
        } else if (ch.length > 0) {
            root.pendingInputText += ch;
        }
    }

    readonly property bool showingApproval: !root.expanded && NovaDaemon.urgentApproval !== null
    readonly property bool showingQuestion: !root.expanded && !showingApproval && NovaDaemon.urgentQuestion !== null
    readonly property bool showingToast: !root.expanded && !showingApproval && !showingQuestion && NotifService.activeToast !== null
    readonly property bool showingWorkspace: !root.expanded && !showingApproval && !showingQuestion && !showingToast && IslandState.transientKind === "workspace"
    readonly property bool showingVolume: !root.expanded && !showingApproval && !showingQuestion && !showingToast && IslandState.transientKind === "volume"
    readonly property bool showingBrightness: !root.expanded && !showingApproval && !showingQuestion && !showingToast && IslandState.transientKind === "brightness"
    readonly property bool showingLayout: !root.expanded && !showingApproval && !showingQuestion && !showingToast && IslandState.transientKind === "layout"
    readonly property bool audioStatusActive: SystemState.audioMuted || SystemState.micActive
    readonly property bool liveVoiceActive: NovaDaemon.voiceState === "live_talk" || NovaDaemon.voiceState === "live_translate"
    readonly property bool recordingVoiceActive: NovaDaemon.voiceState === "recording" || NovaDaemon.voiceState === "transcribing"
    readonly property bool showingLiveVoice: !root.expanded && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && liveVoiceActive
    readonly property bool showingRecordingVoice: !root.expanded && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && !showingLiveVoice && recordingVoiceActive
    readonly property bool showingAudioStatus: !root.expanded && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && !showingLiveVoice && !showingRecordingVoice && audioStatusActive
    readonly property bool showingVisualizer: !root.expanded && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && !showingLiveVoice && !showingRecordingVoice && !showingAudioStatus && MediaViz.active
    readonly property bool showingIdle: !root.expanded && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && !showingLiveVoice && !showingRecordingVoice && !showingAudioStatus && !showingVisualizer

    function fallbackWidthForTab(tab) {
        if (tab === "agents" || tab === "chat") return 920;
        if (tab === "clip") return 840;
        if (tab === "apps") return 1060;
        if (tab === "system") return 988;
        return 620;
    }

    function fallbackHeightForTab(tab) {
        if (tab === "agents" || tab === "chat") return 460;
        if (tab === "apps") return 580;
        if (tab === "system") return 370;
        if (tab === "clip") return 470;
        if (tab === "focus") return 200;
        return 398;
    }

    function handleEscapeKey() {
        if (activeLoader && activeLoader.status === Loader.Ready
            && activeLoader.item
            && typeof activeLoader.item.handleEscape === "function"
            && activeLoader.item.handleEscape()) {
            return;
        }
        // Normal Esc never closes the notch (only Super+Esc or the tab toggle shortcut closes it)
        if (IslandState.navZone === "sub") {
            IslandState.navZone = "main";
        }
    }

    readonly property int headerHeight: 46
    readonly property int foldedHeight: 26
    readonly property int transientHeight: 26
    // Publishes album-art palette to MediaViz so the collapsed visualizer matches the song
    MediaPalette { id: mediaPalette }

    // Reference collapsed size = plain idle pill (date + time). Media visualizer and volume/brightness reuse it.
    TextMetrics { id: refDateM; font.family: Theme.fontUI; font.pixelSize: Theme.fontSizeBar; font.weight: Font.Medium;   text: SystemState.dateText }
    TextMetrics { id: refTimeM; font.family: Theme.fontUI; font.pixelSize: Theme.fontSizeBar; font.weight: Font.DemiBold; text: SystemState.timeText }
    readonly property int restContentWidth: Math.round(refDateM.advanceWidth + clockRow.spacing + refTimeM.advanceWidth)
    readonly property int foldedWidth: Math.round((showingRecordingVoice ? Math.max(restContentWidth, 136) : ((showingLiveVoice || showingVisualizer || showingAudioStatus || showingVolume || showingBrightness || showingWorkspace || showingLayout) ? restContentWidth : clockRow.implicitWidth)) + (idleMouse.containsMouse ? 30 : 26))

    // Symmetric liquid notch radius (bottom corner == top ear across all states)
    readonly property real notchCurveRadius: 18
    readonly property real targetNotchRadius: notchCurveRadius
    readonly property real targetNotchEarW:   notchCurveRadius
    readonly property real targetNotchEarH:   notchCurveRadius
    property real notchRadius: notchCurveRadius
    property real notchEarW:   notchCurveRadius
    property real notchEarH:   notchCurveRadius

    // Explicit target properties + deterministic animations (avoids QML Behavior duration race)
    property bool _readyForAnim: false
    property bool _openingAnim: false

    Timer {
        id: openingAnimTimer
        interval: Math.round(240 * root.animSlowMo)
        onTriggered: root._openingAnim = false
    }

    readonly property real targetWidth: {
        if (expanded) return expandedWidth;
        if (showingApproval) return approvalWidth;
        if (showingQuestion) return questionWidth;
        if (showingToast) return toastWidth;
        if (showingWorkspace) return wsMorphInner.wsCount <= Config.persistentWorkspaces ? foldedWidth : Math.max(foldedWidth, Math.round(wsMorphInner.implicitWidth + 26));
        if (showingVolume || showingBrightness || showingLayout) return foldedWidth;
        return foldedWidth;
    }
    readonly property real targetHeight: {
        if (expanded) return expandedHeight;
        if (showingApproval) return approvalHeight;
        if (showingQuestion) return questionHeight;
        if (showingToast) return 58;
        if (showingWorkspace || showingVolume || showingBrightness || showingLayout) return transientHeight;
        return foldedHeight;
    }
    readonly property real targetRadius: expanded ? 16 : ((showingApproval || showingQuestion) ? 15 : (showingToast ? 14 : (Config.enableTopBar ? 9 : 13)))

    SequentialAnimation {
        id: widthSeq
        PauseAnimation { id: widthPause; duration: 0 }
        NumberAnimation { id: widthAnim; target: root; property: "width"; easing.type: Easing.BezierSpline }
    }
    SequentialAnimation {
        id: heightSeq
        PauseAnimation { id: heightPause; duration: 0 }
        NumberAnimation { id: heightAnim; target: root; property: "height"; easing.type: Easing.BezierSpline }
    }
    NumberAnimation { id: radiusAnim;      target: root; property: "radius";      easing.type: Easing.BezierSpline }
    NumberAnimation { id: notchRadiusAnim; target: root; property: "notchRadius"; easing.type: Easing.BezierSpline }
    NumberAnimation { id: notchEarWAnim;   target: root; property: "notchEarW";   easing.type: Easing.BezierSpline }
    NumberAnimation { id: notchEarHAnim;   target: root; property: "notchEarH";   easing.type: Easing.BezierSpline }

    function animateAxis(seq, pauseObj, animObj, propName, targetVal, delayMs, dur, curve) {
        if (!root._readyForAnim) {
            root[propName] = targetVal;
            return;
        }
        seq.stop();
        pauseObj.duration = Math.round(delayMs * root.animSlowMo);
        animObj.duration = Math.round(dur * root.animSlowMo);
        animObj.easing.bezierCurve = curve;
        animObj.to = targetVal;
        seq.start();
    }

    function animateGeometry(anim, propName, targetVal, dur, curve) {
        if (!root._readyForAnim) {
            root[propName] = targetVal;
            return;
        }
        anim.stop();
        anim.duration = Math.round(dur * root.animSlowMo);
        anim.easing.bezierCurve = curve;
        anim.to = targetVal;
        anim.start();
    }

    function geomTiming(axis) {
        const expanding = root.expanded && (!root.keepContentAlive || root._openingAnim);
        const collapsing = !root.expanded && root.keepContentAlive;
        if (expanding) {
            // Same start (0ms) and same end (220ms); smooth deceleration, width leads slightly
            if (axis === "width")  return { delay: 0, dur: 220, curve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0] };
            if (axis === "height") return { delay: 0, dur: 220, curve: [0.30, 0.82, 0.26, 1.0, 1.0, 1.0] };
            return { delay: 0, dur: 220, curve: [0.24, 0.89, 0.25, 1.0, 1.0, 1.0] };
        }
        if (collapsing) {
            // Mirror-reverse ratio: same start (0ms) and same end (200ms); height tucks faster, width gathers softer
            if (axis === "height") return { delay: 0, dur: 200, curve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0] };
            if (axis === "width")  return { delay: 0, dur: 200, curve: [0.30, 0.82, 0.26, 1.0, 1.0, 1.0] };
            return { delay: 0, dur: 200, curve: [0.24, 0.89, 0.25, 1.0, 1.0, 1.0] };
        }
        if (root.expanded) {
            return { delay: 0, dur: 220, curve: [0.22, 0.90, 0.26, 1.0, 1.0, 1.0] };
        }
        return { delay: 0, dur: 190, curve: [0.20, 0.92, 0.26, 1.0, 1.0, 1.0] };
    }

    onTargetWidthChanged:       { const t = root.geomTiming("width");  root.animateAxis(widthSeq, widthPause, widthAnim, "width", root.targetWidth, t.delay, t.dur, t.curve); }
    onTargetHeightChanged:      { const t = root.geomTiming("height"); root.animateAxis(heightSeq, heightPause, heightAnim, "height", root.targetHeight, t.delay, t.dur, t.curve); }
    onTargetRadiusChanged:      { const t = root.geomTiming("radius"); root.animateGeometry(radiusAnim,      "radius",      root.targetRadius,      t.dur, t.curve); }
    onTargetNotchRadiusChanged: { const t = root.geomTiming("radius"); root.animateGeometry(notchRadiusAnim, "notchRadius", root.targetNotchRadius, t.dur, t.curve); }
    onTargetNotchEarWChanged:   { const t = root.geomTiming("radius"); root.animateGeometry(notchEarWAnim,   "notchEarW",   root.targetNotchEarW,   t.dur, t.curve); }
    onTargetNotchEarHChanged:   { const t = root.geomTiming("radius"); root.animateGeometry(notchEarHAnim,   "notchEarH",   root.targetNotchEarH,   t.dur, t.curve); }

    Component.onCompleted: {
        root.width = root.targetWidth;
        root.height = root.targetHeight;
        root.radius = root.targetRadius;
        root.notchRadius = root.targetNotchRadius;
        root.notchEarW = root.targetNotchEarW;
        root.notchEarH = root.targetNotchEarH;
        root._readyForAnim = true;
        if (root.expanded) {
            root.keepContentAlive = true;
            root._openingAnim = true;
            openingAnimTimer.restart();
            NotifService.dismissToast();
            expandedBody.startExpandContent();
            if (IslandState.navZone !== "content") {
                root.focusNavHost();
            }
        }
    }
    readonly property int approvalWidth: Math.min(maxWidth, 580)
    readonly property int approvalHeight: Math.max(142, Math.min(254, Math.round(approvalLayout.implicitHeight + 24)))
    readonly property int questionWidth: Math.min(maxWidth, 580)
    readonly property int questionHeight: Math.max(150, Math.min(410, Math.round(questionLayout.implicitHeight + 24)))
    readonly property int toastWidth: Math.min(maxWidth, 400)
    readonly property bool displayedSlotReady: !!(displayedLoader && displayedLoader.status === Loader.Ready && displayedLoader.item !== null)
    readonly property int expandedWidth: Math.min(
        maxWidth,
        (displayedSlotReady && displayedLoader.item.preferredWidth)
            ? displayedLoader.item.preferredWidth
            : fallbackWidthForTab(root.displayedTab)
    )
    readonly property int expandedHeight: headerHeight + (
        displayedSlotReady
            ? displayedLoader.item.preferredHeight
            : fallbackHeightForTab(root.displayedTab)
    )

    readonly property bool hasUrgentAgent: NovaDaemon.waitingCount > 0
    readonly property bool hasActiveAgent: NovaDaemon.activeSessionCount > 0
    readonly property bool showAgentSummary: (hasUrgentAgent || hasActiveAgent) && NovaDaemon.statusSummary.length > 0
    readonly property bool showFocusBadge: !showAgentSummary && NovaDaemon.focusRunning

    Connections {
        target: Hyprland
        function onFocusedWorkspaceChanged() {
            IslandState.showTransient("workspace", 1450);
        }
    }

    function stepWorkspace(direction) {
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + direction + "\" })");
        } else {
            Hyprland.dispatch("workspace " + direction);
        }
    }

    onExpandedChanged: {
        if (expanded) {
            collapseTimer.stop();
            root._openingAnim = true;
            openingAnimTimer.restart();
            keepContentAlive = true;
            NotifService.dismissToast();
            if (IslandState.navZone !== "content") {
                root.focusNavHost();
            }
        } else {
            root._openingAnim = false;
            openingAnimTimer.stop();
            root.pendingInputText = "";
            collapseTimer.restart();
        }
    }

    Connections {
        target: IslandState
        function onActiveTabChanged() {
            if (root.expanded && !root.pendingExpandReveal) {
                root.switchToActiveTab(IslandState.activeTab);
            } else {
                root.lastTabIndex = root.tabIndexFor(IslandState.activeTab);
            }
        }
        function onNavZoneChanged() {
            if (IslandState.navZone !== "content") {
                root.focusNavHost();
            }
        }
        function onOpenSerialChanged() {
            if (IslandState.navZone !== "content") {
                root.focusNavHost();
            }
        }
    }

    Timer {
        id: collapseTimer
        interval: Math.round(260 * root.animSlowMo)
        onTriggered: {
            root.keepContentAlive = false;
            root.isTabSwitching = false;
        }
    }

    // Keyboard shortcuts active whenever Island is expanded
    Shortcut { enabled: root.expanded; sequence: "Escape"; onActivated: root.handleEscapeKey() }
    Shortcut { enabled: root.expanded; sequence: "Alt+1"; onActivated: IslandState.switchTab("search") }
    Shortcut { enabled: root.expanded; sequence: "Alt+2"; onActivated: IslandState.switchTab("agents") }
    Shortcut { enabled: root.expanded; sequence: "Alt+3"; onActivated: IslandState.switchTab("chat") }
    Shortcut { enabled: root.expanded; sequence: "Alt+4"; onActivated: IslandState.switchTab("system") }
    Shortcut { enabled: root.expanded; sequence: "Alt+5"; onActivated: IslandState.switchTab("apps") }
    Shortcut { enabled: root.expanded; sequence: "Alt+6"; onActivated: IslandState.switchTab("focus") }
    Shortcut { enabled: root.expanded; sequence: "Alt+7"; onActivated: IslandState.switchTab("clip") }
    Shortcut { enabled: root.expanded; sequence: "Alt+Left"; onActivated: IslandState.stepMainTab(-1) }
    Shortcut { enabled: root.expanded; sequence: "Alt+Right"; onActivated: IslandState.stepMainTab(1) }

    // Centralized keyboard router for Main Tabs & Sub-Tabs zones
    Item {
        id: navKeyHost
        focus: root.expanded && IslandState.navZone !== "content"
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                root.handleEscapeKey();
                return;
            }
            if (event.modifiers & Qt.AltModifier) {
                if (event.key === Qt.Key_1) { event.accepted = true; IslandState.switchTab("search"); return; }
                if (event.key === Qt.Key_2) { event.accepted = true; IslandState.switchTab("agents"); return; }
                if (event.key === Qt.Key_3) { event.accepted = true; IslandState.switchTab("chat"); return; }
                if (event.key === Qt.Key_4) { event.accepted = true; IslandState.switchTab("system"); return; }
                if (event.key === Qt.Key_5) { event.accepted = true; IslandState.switchTab("apps"); return; }
                if (event.key === Qt.Key_6) { event.accepted = true; IslandState.switchTab("focus"); return; }
                if (event.key === Qt.Key_7) { event.accepted = true; IslandState.switchTab("clip"); return; }
                if (event.key === Qt.Key_Left) { event.accepted = true; IslandState.stepMainTab(-1); return; }
                if (event.key === Qt.Key_Right) { event.accepted = true; IslandState.stepMainTab(1); return; }
            }

            const isPrintable = event.text
                && event.text.length === 1
                && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                && event.key !== Qt.Key_Space
                && event.key !== Qt.Key_Tab
                && event.key !== Qt.Key_Backspace
                && event.key !== Qt.Key_Delete
                && event.text >= " ";

            if (IslandState.navZone === "main") {
                if (event.key === Qt.Key_Left) {
                    event.accepted = true;
                    IslandState.stepMainTab(-1);
                } else if (event.key === Qt.Key_Right) {
                    event.accepted = true;
                    IslandState.stepMainTab(1);
                } else if (event.key === Qt.Key_Down) {
                    event.accepted = true;
                    if (IslandState.hasSubTabs(IslandState.activeTab)) {
                        IslandState.navZone = "sub";
                    } else {
                        root.enterContent("");
                    }
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    event.accepted = true;
                    if (IslandState.activeTab === "system") {
                        IslandState.navZone = "sub";
                    } else {
                        root.enterContent("");
                    }
                } else if (isPrintable && IslandState.activeTab !== "system") {
                    event.accepted = true;
                    root.enterContent(event.text);
                }
            } else if (IslandState.navZone === "sub") {
                if (event.key === Qt.Key_Left) {
                    event.accepted = true;
                    if (activeLoader.item && typeof activeLoader.item.stepSubTab === "function") {
                        activeLoader.item.stepSubTab(-1);
                    }
                } else if (event.key === Qt.Key_Right) {
                    event.accepted = true;
                    if (activeLoader.item && typeof activeLoader.item.stepSubTab === "function") {
                        activeLoader.item.stepSubTab(1);
                    }
                } else if (event.key === Qt.Key_Up) {
                    event.accepted = true;
                    IslandState.navZone = "main";
                } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    event.accepted = true;
                    if (IslandState.activeTab !== "system") {
                        root.enterContent("");
                    }
                } else if (isPrintable && IslandState.activeTab !== "system") {
                    event.accepted = true;
                    root.enterContent(event.text);
                }
            }
        }
    }

    // Keyboard focus host for live question card (passive until user presses Super+Return or clicks to focus)
    function focusQuestionHost() {
        Qt.callLater(() => {
            if (!root.showingQuestion || !IslandState.questionFocused) return;
            if (questionCard.isOtherSelected) {
                qCustomInput.forceActiveFocus();
            } else {
                questionKeyHost.forceActiveFocus();
            }
        });
        questionFocusKickTimer.restart();
    }

    Timer {
        id: questionFocusKickTimer
        interval: 45
        repeat: false
        onTriggered: {
            if (!root.showingQuestion || !IslandState.questionFocused) return;
            if (questionCard.isOtherSelected) {
                qCustomInput.forceActiveFocus();
            } else {
                questionKeyHost.forceActiveFocus();
            }
        }
    }

    Connections {
        target: root.panelWindow
        ignoreUnknownSignals: true
        function onActiveChanged() {
            if (!root.panelWindow || !root.panelWindow.active || !IslandState.questionFocused) return;
            if (root.showingQuestion) {
                root.focusQuestionHost();
            }
        }
    }

    Connections {
        target: IslandState
        function onQuestionFocusedChanged() {
            if (IslandState.questionFocused && root.showingQuestion) {
                questionCard.armKeyboard();
            }
        }
        function onQuestionFocusSerialChanged() {
            if (IslandState.questionFocused && root.showingQuestion) {
                root.focusQuestionHost();
            }
        }
    }

    onShowingQuestionChanged: {
        if (root.showingQuestion && questionCard.req && IslandState.questionFocused) {
            questionCard.armKeyboard();
        }
    }

    Item {
        id: questionKeyHost
        focus: root.showingQuestion && IslandState.questionFocused && !questionCard.isOtherSelected
        Keys.onPressed: event => {
            if (event.modifiers & Qt.MetaModifier) return;
            if (!root.showingQuestion || !questionCard.req) return;
            const total = questionCard.totalOptionCount;
            if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
                event.accepted = true;
                if (total > 0) {
                    questionCard.selectedIdx = (questionCard.selectedIdx - 1 + total) % total;
                    questionCard.ensureOptionVisible(questionCard.selectedIdx);
                    if (questionCard.isOtherSelected) {
                        root.focusQuestionHost();
                    }
                }
            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
                event.accepted = true;
                if (total > 0) {
                    questionCard.selectedIdx = (questionCard.selectedIdx + 1) % total;
                    questionCard.ensureOptionVisible(questionCard.selectedIdx);
                    if (questionCard.isOtherSelected) {
                        root.focusQuestionHost();
                    }
                }
            } else if (event.key === Qt.Key_Left) {
                if (questionCard.currentStep > 0) {
                    event.accepted = true;
                    questionCard.goBackStep();
                }
            } else if (event.key === Qt.Key_Space) {
                if (questionCard.isMulti && questionCard.selectedIdx < questionCard.currentOptions.length) {
                    event.accepted = true;
                    questionCard.toggleMultiOption(questionCard.selectedIdx);
                }
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                if (!questionCard.keyboardArmed || questionCard.selectedIdx >= questionCard.currentOptions.length) return;
                if (!questionCard.isMulti) {
                    questionCard.commitAnswer(String(questionCard.currentOptions[questionCard.selectedIdx] || ""));
                } else {
                    if (questionCard.canSubmitMulti) {
                        questionCard.submitMulti();
                    } else {
                        questionCard.toggleMultiOption(questionCard.selectedIdx);
                    }
                }
            } else if (event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                const numIdx = event.key - Qt.Key_1;
                if (numIdx < total) {
                    event.accepted = true;
                    questionCard.selectedIdx = numIdx;
                    questionCard.ensureOptionVisible(numIdx);
                    if (numIdx === questionCard.otherIdx) {
                        root.focusQuestionHost();
                    } else if (questionCard.isMulti) {
                        questionCard.toggleMultiOption(numIdx);
                    }
                }
            } else if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                SearchService.yieldQuestionFocus();
            }
        }
    }

    y: Config.enableTopBar ? (baseTop + 3) : 0
    border.width: 0
    clip: true

    color: Config.enableTopBar ? Theme.glassPanel : "transparent"

    // Variant 1a: Folded idle pill (pure opacity fade — no y/scale movement)
    RowLayout {
        id: clockRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        height: root.foldedHeight
        spacing: 8
        visible: opacity > 0.01

        Component.onCompleted: {
            clockRow.opacity = root.showingIdle ? 1.0 : 0.0;
        }

        SequentialAnimation {
            id: clockFadeInDelayed
            PauseAnimation { duration: Math.round(90 * root.animSlowMo) }
            NumberAnimation { target: clockRow; property: "opacity"; to: 1.0; duration: Math.round(210 * root.animSlowMo); easing.type: Easing.InOutSine }
        }

        NumberAnimation {
            id: clockFadeInFast
            target: clockRow
            property: "opacity"
            to: 1.0
            duration: 280
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: clockFadeOut
            target: clockRow
            property: "opacity"
            to: 0.0
            duration: 190
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: clockTuckOut
            target: clockRow
            property: "opacity"
            to: 0.0
            duration: Math.round(45 * root.animSlowMo)
            easing.type: Easing.OutQuad
        }

        Connections {
            target: root
            function onShowingIdleChanged() {
                clockFadeInDelayed.stop();
                clockFadeInFast.stop();
                clockFadeOut.stop();
                clockTuckOut.stop();
                if (root.showingIdle) {
                    if (root.keepContentAlive) {
                        clockFadeInDelayed.start();
                    } else {
                        clockFadeInFast.start();
                    }
                } else {
                    if (root.expanded) {
                        clockTuckOut.start();
                    } else {
                        clockFadeOut.start();
                    }
                }
            }
        }

        // Dynamic live dot: Urgent Waiting > Active Agent > Focus > Unread Notification
        Rectangle {
            id: liveDot
            visible: false
            Layout.alignment: Qt.AlignVCenter
            width: 6
            height: 6
            radius: 3
            color: {
                if (root.hasUrgentAgent) return Theme.yellow;
                if (root.hasActiveAgent) return Theme.accent;
                if (root.showFocusBadge) return Theme.green;
                return Theme.accent;
            }

            SequentialAnimation on opacity {
                running: false
                loops: Animation.Infinite
                alwaysRunToEnd: false
                NumberAnimation { to: 0.35; duration: 750; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: 750; easing.type: Easing.InOutSine }
            }
        }

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            text: {
                if (root.showAgentSummary) return NovaDaemon.statusSummary;
                if (root.showFocusBadge) return "󱎫 " + NovaDaemon.focusTimeText;
                return SystemState.dateText;
            }
            color: {
                if (root.hasUrgentAgent) return Theme.yellow;
                if (root.hasActiveAgent) return Theme.accent;
                if (root.showFocusBadge) return Theme.green;
                return Theme.textSecondary;
            }
            font.family: root.showFocusBadge ? Theme.fontIcon : Theme.fontUI
            font.pixelSize: Theme.fontSizeBar
            font.weight: (root.showAgentSummary || root.showFocusBadge) ? Font.DemiBold : Font.Medium
        }

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            text: SystemState.timeText
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: Theme.fontSizeBar
            font.weight: Font.DemiBold
        }

        // Conditional micro-hints shown in Island-Only Mode only when relevant
        Text {
            visible: !Config.enableTopBar && SystemState.hasBattery && !SystemState.batteryCharging && SystemState.batteryPercent <= 25
            Layout.alignment: Qt.AlignVCenter
            text: SystemState.batteryIcon + " " + SystemState.batteryPercent + "%"
            color: SystemState.batteryCritical ? Theme.red : Theme.yellow
            font.family: Theme.fontIcon
            font.pixelSize: 12
        }
    }

    // Variant 1b: Folded music visualizer (separate collapsed stage, pure opacity fade — no y/scale movement)
    Item {
        id: vizWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.restContentWidth
        height: root.foldedHeight
        visible: opacity > 0.01

        Component.onCompleted: {
            vizWrap.opacity = root.showingVisualizer ? 1.0 : 0.0;
        }

        SequentialAnimation {
            id: vizFadeInDelayed
            PauseAnimation { duration: Math.round(90 * root.animSlowMo) }
            NumberAnimation { target: vizWrap; property: "opacity"; to: 1.0; duration: Math.round(210 * root.animSlowMo); easing.type: Easing.InOutSine }
        }

        NumberAnimation {
            id: vizFadeInFast
            target: vizWrap
            property: "opacity"
            to: 1.0
            duration: 280
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: vizFadeOut
            target: vizWrap
            property: "opacity"
            to: 0.0
            duration: 190
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: vizTuckOut
            target: vizWrap
            property: "opacity"
            to: 0.0
            duration: Math.round(45 * root.animSlowMo)
            easing.type: Easing.OutQuad
        }

        Connections {
            target: root
            function onShowingVisualizerChanged() {
                vizFadeInDelayed.stop();
                vizFadeInFast.stop();
                vizFadeOut.stop();
                vizTuckOut.stop();
                if (root.showingVisualizer) {
                    if (root.keepContentAlive) {
                        vizFadeInDelayed.start();
                    } else {
                        vizFadeInFast.start();
                    }
                } else {
                    if (root.expanded) {
                        vizTuckOut.start();
                    } else {
                        vizFadeOut.start();
                    }
                }
            }
        }

        NotchBars {
            anchors.centerIn: parent
            width: root.restContentWidth
        }
    }

    // Variant 1b1: Folded Gemini Live Voice visualizer (moves with your mic & NOVA's voice)
    Item {
        id: liveVoiceWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.restContentWidth
        height: root.foldedHeight
        visible: opacity > 0.01

        Component.onCompleted: {
            liveVoiceWrap.opacity = root.showingLiveVoice ? 1.0 : 0.0;
        }

        NumberAnimation {
            id: liveVoiceFadeIn
            target: liveVoiceWrap
            property: "opacity"
            to: 1.0
            duration: 220
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: liveVoiceFadeOut
            target: liveVoiceWrap
            property: "opacity"
            to: 0.0
            duration: 180
            easing.type: Easing.InOutSine
        }

        Connections {
            target: root
            function onShowingLiveVoiceChanged() {
                liveVoiceFadeIn.stop();
                liveVoiceFadeOut.stop();
                if (root.showingLiveVoice) liveVoiceFadeIn.start();
                else liveVoiceFadeOut.start();
            }
        }

        LiveVoiceBars {
            anchors.centerIn: parent
            width: root.restContentWidth
        }
    }

    // Variant 1b1r: Folded Recording indicator (pulsing red dot + mini visualizer + elapsed timer)
    Item {
        id: recordingVoiceWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(root.restContentWidth, 136)
        height: root.foldedHeight
        visible: opacity > 0.01

        Component.onCompleted: {
            recordingVoiceWrap.opacity = root.showingRecordingVoice ? 1.0 : 0.0;
        }

        NumberAnimation {
            id: recVoiceFadeIn
            target: recordingVoiceWrap
            property: "opacity"
            to: 1.0
            duration: 200
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: recVoiceFadeOut
            target: recordingVoiceWrap
            property: "opacity"
            to: 0.0
            duration: 180
            easing.type: Easing.InOutSine
        }

        Connections {
            target: root
            function onShowingRecordingVoiceChanged() {
                recVoiceFadeIn.stop();
                recVoiceFadeOut.stop();
                if (root.showingRecordingVoice) recVoiceFadeIn.start();
                else recVoiceFadeOut.start();
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 2
            anchors.rightMargin: 2
            spacing: 7
            visible: NovaDaemon.voiceState === "recording"

            Rectangle {
                id: recDot
                width: 7
                height: 7
                radius: 3.5
                color: Theme.red
                Layout.alignment: Qt.AlignVCenter

                SequentialAnimation on opacity {
                    running: root.showingRecordingVoice && NovaDaemon.voiceState === "recording"
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.35; duration: 650; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
                }
            }

            LiveVoiceBars {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                barCount: 10
                implicitHeight: 16
                barColor: Theme.accent
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: NovaDaemon.voiceElapsedText
                color: Theme.textPrimary
                font.family: Theme.fontIcon
                font.pixelSize: Theme.fontSizeBar - 1
                font.weight: Font.DemiBold
            }
        }

        Text {
            anchors.centerIn: parent
            visible: NovaDaemon.voiceState === "transcribing"
            text: "Transcribing…"
            color: Theme.accent
            font.family: Theme.fontUI
            font.pixelSize: Theme.fontSizeBar - 1
            font.weight: Font.Medium
        }
    }

    // Variant 1b2: Folded persistent Sound Mute / Mic Active status (pure opacity fade, same notch size)
    Item {
        id: audioStatusWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.restContentWidth
        height: root.foldedHeight
        visible: opacity > 0.01

        property bool _latchedMute: false
        property bool _latchedMic: false
        readonly property bool showBoth: _latchedMute && _latchedMic

        function syncLatched() {
            if (SystemState.audioMuted || SystemState.micActive) {
                _latchedMute = SystemState.audioMuted;
                _latchedMic = SystemState.micActive;
            }
        }

        Component.onCompleted: {
            syncLatched();
            audioStatusWrap.opacity = root.showingAudioStatus ? 1.0 : 0.0;
        }

        Connections {
            target: SystemState
            function onAudioMutedChanged() { audioStatusWrap.syncLatched(); }
            function onMicActiveChanged() { audioStatusWrap.syncLatched(); }
        }

        SequentialAnimation {
            id: audioFadeInDelayed
            PauseAnimation { duration: Math.round(90 * root.animSlowMo) }
            NumberAnimation { target: audioStatusWrap; property: "opacity"; to: 1.0; duration: Math.round(210 * root.animSlowMo); easing.type: Easing.InOutSine }
        }

        NumberAnimation {
            id: audioFadeInFast
            target: audioStatusWrap
            property: "opacity"
            to: 1.0
            duration: 280
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: audioFadeOut
            target: audioStatusWrap
            property: "opacity"
            to: 0.0
            duration: 190
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: audioTuckOut
            target: audioStatusWrap
            property: "opacity"
            to: 0.0
            duration: Math.round(45 * root.animSlowMo)
            easing.type: Easing.OutQuad
        }

        Connections {
            target: root
            function onShowingAudioStatusChanged() {
                audioFadeInDelayed.stop();
                audioFadeInFast.stop();
                audioFadeOut.stop();
                audioTuckOut.stop();
                if (root.showingAudioStatus) {
                    audioStatusWrap.syncLatched();
                    if (root.keepContentAlive) {
                        audioFadeInDelayed.start();
                    } else {
                        audioFadeInFast.start();
                    }
                } else {
                    if (root.expanded) {
                        audioTuckOut.start();
                    } else {
                        audioFadeOut.start();
                    }
                }
            }
        }

        Row {
            anchors.centerIn: parent
            spacing: audioStatusWrap.showBoth ? 5 : 6

            // Sound muted part
            Row {
                visible: audioStatusWrap._latchedMute
                anchors.verticalCenter: parent.verticalCenter
                spacing: audioStatusWrap.showBoth ? 4 : 6

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰖁"
                    color: Theme.yellow
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: audioStatusWrap.showBoth ? "Mute" : "Muted"
                    color: Theme.yellow
                    font.family: Theme.fontUI
                    font.pixelSize: audioStatusWrap.showBoth ? 11 : 12
                    font.weight: Font.DemiBold
                }
            }

            Text {
                visible: audioStatusWrap.showBoth
                anchors.verticalCenter: parent.verticalCenter
                text: "·"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Bold
            }

            // Mic active (unmuted) part
            Row {
                visible: audioStatusWrap._latchedMic
                anchors.verticalCenter: parent.verticalCenter
                spacing: audioStatusWrap.showBoth ? 4 : 6

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰍬"
                    color: Theme.red
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: audioStatusWrap.showBoth ? "Mic" : "Mic On"
                    color: Theme.red
                    font.family: Theme.fontUI
                    font.pixelSize: audioStatusWrap.showBoth ? 11 : 12
                    font.weight: Font.DemiBold
                }
            }
        }
    }

    // Click folded pill to expand into the most relevant tab; scroll to switch workspaces
    MouseArea {
        id: idleMouse
        anchors.fill: parent
        enabled: root.showingIdle || root.showingLiveVoice || root.showingVisualizer || root.showingAudioStatus
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (root.showingLiveVoice) {
                IslandState.openMode("chat");
            } else if (root.hasUrgentAgent || root.hasActiveAgent) {
                IslandState.openMode("agents");
            } else if (root.showFocusBadge) {
                IslandState.openMode("focus");
            } else if (root.showingVisualizer || root.showingAudioStatus) {
                IslandState.openMode("system");
            } else {
                IslandState.openMode("search");
            }
        }
        onWheel: wheel => {
            if (wheel.angleDelta.y > 0) root.stepWorkspace("e-1");
            else if (wheel.angleDelta.y < 0) root.stepWorkspace("e+1");
        }
    }

    // Variant 1c: Transient Workspace Switch Morph (auto-returns to clock after ~1.45s)
    Item {
        id: wsMorphWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(root.restContentWidth, wsMorphInner.implicitWidth) + 26
        height: root.transientHeight
        visible: opacity > 0.01

        Component.onCompleted: {
            wsMorphWrap.opacity = root.showingWorkspace ? 1.0 : 0.0;
        }

        NumberAnimation {
            id: wsFadeIn
            target: wsMorphWrap
            property: "opacity"
            to: 1.0
            duration: Math.round(220 * root.animSlowMo)
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: wsFadeOut
            target: wsMorphWrap
            property: "opacity"
            to: 0.0
            duration: Math.round(220 * root.animSlowMo)
            easing.type: Easing.InOutSine
        }

        NumberAnimation {
            id: wsTuckOut
            target: wsMorphWrap
            property: "opacity"
            to: 0.0
            duration: Math.round(45 * root.animSlowMo)
            easing.type: Easing.OutQuad
        }

        Connections {
            target: root
            function onShowingWorkspaceChanged() {
                wsFadeIn.stop();
                wsFadeOut.stop();
                wsTuckOut.stop();
                if (root.showingWorkspace) {
                    wsFadeIn.start();
                } else {
                    if (root.expanded) {
                        wsTuckOut.start();
                    } else {
                        wsFadeOut.start();
                    }
                }
            }
            function onExpandedChanged() {
                if (root.expanded && wsMorphWrap.opacity > 0.01) {
                    wsFadeIn.stop();
                    wsFadeOut.stop();
                    wsTuckOut.start();
                }
            }
        }

        HoverHandler {
            onHoveredChanged: {
                if (root.showingWorkspace) {
                    IslandState.transientHovered = hovered;
                } else {
                    IslandState.transientHovered = false;
                }
            }
        }

        Workspaces {
            id: wsMorphInner
            anchors.centerIn: parent
            compact: false
            targetWidth: root.restContentWidth
        }
    }

    // Variant 1d: Transient Volume Meter Morph (separate from brightness so fade-out never flips color)
    RowLayout {
        id: volumeMorphRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.restContentWidth
        height: root.transientHeight
        spacing: 8
        opacity: root.showingVolume ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation { duration: root.expanded ? Math.round(45 * root.animSlowMo) : 220; easing.type: root.expanded ? Easing.OutQuad : Easing.InOutSine }
        }

        readonly property int pct: SystemState.audioMuted ? 0 : SystemState.volumePercent

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.minimumWidth: 16
            Layout.preferredWidth: 16
            Layout.maximumWidth: 16
            horizontalAlignment: Text.AlignHCenter
            text: SystemState.volumeIcon
            color: SystemState.audioMuted ? Theme.textMuted : Theme.accent
            font.family: Theme.fontIcon
            font.pixelSize: 13
            transform: Translate { x: SystemState.volumeIcon === "󰕿" ? -1.5 : 0 }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            height: 6
            radius: height / 2
            color: "#26ffffff"

            Rectangle {
                width: parent.width * Math.max(0.0, Math.min(1.0, volumeMorphRow.pct / 100.0))
                height: parent.height
                radius: height / 2
                color: Theme.accent

                Behavior on width {
                    enabled: volumeMorphRow.visible && volumeMorphRow.opacity > 0.95
                    NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                }
            }
        }
    }

    // Variant 1e: Transient Brightness Meter Morph
    RowLayout {
        id: brightnessMorphRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.restContentWidth
        height: root.transientHeight
        spacing: 8
        opacity: root.showingBrightness ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation { duration: root.expanded ? Math.round(45 * root.animSlowMo) : 220; easing.type: root.expanded ? Easing.OutQuad : Easing.InOutSine }
        }

        readonly property int pct: SystemState.brightnessPercent

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.minimumWidth: 16
            Layout.preferredWidth: 16
            Layout.maximumWidth: 16
            horizontalAlignment: Text.AlignHCenter
            text: "󰖨"
            color: Theme.yellow
            font.family: Theme.fontIcon
            font.pixelSize: 14
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            height: 6
            radius: height / 2
            color: "#26ffffff"

            Rectangle {
                width: parent.width * Math.max(0.0, Math.min(1.0, brightnessMorphRow.pct / 100.0))
                height: parent.height
                radius: height / 2
                color: Theme.yellow

                Behavior on width {
                    enabled: brightnessMorphRow.visible && brightnessMorphRow.opacity > 0.95
                    NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                }
            }
        }
    }

    // Variant 1e: Transient Keyboard Layout (EN / TH) Morph with smooth TH <-> EN cross-fade
    Item {
        id: layoutMorphRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.restContentWidth
        height: root.transientHeight
        opacity: root.showingLayout ? 1.0 : 0.0
        visible: opacity > 0.01

        readonly property bool isThai: SystemState.keyboardLayout === "TH"

        Behavior on opacity {
            NumberAnimation { duration: root.expanded ? Math.round(45 * root.animSlowMo) : 220; easing.type: root.expanded ? Easing.OutQuad : Easing.InOutSine }
        }

        // Thai (TH) slot
        Row {
            anchors.centerIn: parent
            spacing: 7
            opacity: layoutMorphRow.isThai ? 1.0 : 0.0
            visible: opacity > 0.01

            Behavior on opacity {
                enabled: layoutMorphRow.opacity > 0.01
                NumberAnimation {
                    duration: layoutMorphRow.isThai ? 110 : 65
                    easing.type: layoutMorphRow.isThai ? Easing.OutCubic : Easing.OutQuad
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰌌"
                color: Theme.accent
                font.family: Theme.fontIcon
                font.pixelSize: 13
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Thai (TH)"
                color: Theme.accent
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
        }

        // English (EN) slot
        Row {
            anchors.centerIn: parent
            spacing: 7
            opacity: !layoutMorphRow.isThai ? 1.0 : 0.0
            visible: opacity > 0.01

            Behavior on opacity {
                enabled: layoutMorphRow.opacity > 0.01
                NumberAnimation {
                    duration: !layoutMorphRow.isThai ? 110 : 65
                    easing.type: !layoutMorphRow.isThai ? Easing.OutCubic : Easing.OutQuad
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰌌"
                color: Theme.textSecondary
                font.family: Theme.fontIcon
                font.pixelSize: 13
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "English (EN)"
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
        }
    }

    // Variant 1b: Non-focus-stealing live notification toast inside folded Island
    Item {
        id: toastRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(0, root.toastWidth - 22)
        height: 58
        opacity: root.showingToast ? 1.0 : 0.0
        visible: opacity > 0.01

        readonly property var toastNotif: NotifService.activeToast
        readonly property string toastIconSrc: (toastNotif && toastNotif.appIcon) ? Quickshell.iconPath(toastNotif.appIcon, true) : ""

        Behavior on opacity {
            NumberAnimation { duration: root.expanded ? Math.round(45 * root.animSlowMo) : 220; easing.type: root.expanded ? Easing.OutQuad : Easing.InOutSine }
        }

        MouseArea {
            id: toastMouse
            anchors.fill: parent
            enabled: root.showingToast
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onContainsMouseChanged: NotifService.toastHovered = containsMouse
            onClicked: mouse => {
                NotifService.dismissToast();
                if (mouse.button !== Qt.RightButton) {
                    IslandState.openMode("notifs");
                }
            }
        }

        RowLayout {
            anchors.fill: parent
            spacing: 10

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 32
                height: 32
                radius: 9
                color: Theme.surfaceCard
                clip: true

                IconImage {
                    anchors.centerIn: parent
                    width: 20
                    height: 20
                    visible: toastRow.toastIconSrc.length > 0
                    source: toastRow.toastIconSrc
                }

                Text {
                    anchors.centerIn: parent
                    visible: toastRow.toastIconSrc.length === 0
                    text: "󰂚"
                    color: Theme.accent
                    font.family: Theme.fontIcon
                    font.pixelSize: 15
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: toastRow.toastNotif ? String(toastRow.toastNotif.summary || toastRow.toastNotif.appName || "Notification") : ""
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    maximumLineCount: 1
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    visible: !!(toastRow.toastNotif && toastRow.toastNotif.body && toastRow.toastNotif.body.length > 0)
                    text: toastRow.toastNotif ? String(toastRow.toastNotif.body || "") : ""
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    maximumLineCount: 1
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 22
                implicitHeight: 22
                radius: 6
                color: toastCloseMouse.containsMouse ? "#2ef38ba8" : "transparent"

                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: toastCloseMouse.containsMouse ? Theme.red : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 14
                }

                MouseArea {
                    id: toastCloseMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: NotifService.dismissToast()
                }
            }
        }
    }

    // Variant 1f: Passive live CLI/App Approval Card inside folded Island (controlled via Super+Return / Super+BackSpace / Super+\)
    Item {
        id: approvalCard
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.approvalWidth
        height: approvalLayout.implicitHeight + 24
        opacity: root.showingApproval ? 1.0 : 0.0
        visible: opacity > 0.01
        enabled: root.showingApproval

        readonly property var req: NovaDaemon.urgentApproval
        readonly property int queueCount: NovaDaemon.pendingApprovals ? NovaDaemon.pendingApprovals.length : 0
        readonly property string riskLvl: (req && req.risk && req.risk.level) ? String(req.risk.level).toLowerCase() : "medium"
        readonly property int riskScore: (req && req.risk && typeof req.risk.score === "number") ? req.risk.score : 0
        readonly property color riskCol: (riskLvl === "critical" || riskLvl === "high")
            ? Theme.red
            : (riskLvl === "medium" ? Theme.yellow : Theme.accent)
        readonly property string gotoLabel: {
            const _e = Hyprland.toplevels.values.length;
            return "Go to " + (SearchService.approvalSourceLabel(req) || "CLI");
        }

        function triggerOption(idx) {
            if (!approvalCard.req) return;
            if (idx === 0) SearchService.approveRequest(approvalCard.req);
            else if (idx === 1) SearchService.denyRequest(approvalCard.req);
            else if (idx === 2) SearchService.goToApprovalSource(approvalCard.req);
        }

        readonly property bool isBypassSandbox: {
            if (!req) return false;
            if (req.risk && Array.isArray(req.risk.tags) && req.risk.tags.indexOf("sandbox-bypass") !== -1) return true;
            const args = req.toolArgs;
            if (!args || typeof args !== "object") return false;
            const keys = ["BypassSandbox", "bypassSandbox", "bypass_sandbox"];
            for (let i = 0; i < keys.length; i++) {
                const v = args[keys[i]];
                if (v === true || String(v).trim().toLowerCase() === "true") return true;
            }
            return false;
        }
        readonly property string toolSummary: {
            if (!req || !req.toolArgs || !req.toolArgs.toolSummary) return "";
            return String(req.toolArgs.toolSummary).trim().replace(/^"(.*)"$/, "$1");
        }
        readonly property string riskReasonsText: {
            if (!req || !req.risk || !Array.isArray(req.risk.reasons) || req.risk.reasons.length === 0) return "";
            return req.risk.reasons.join(" · ");
        }
        readonly property var diffPrev: (req && req.diffPreview) ? req.diffPreview : null
        readonly property string bodyPreview: req
            ? String(req.commandLine || req.targetFile || "Requires approval")
            : ""
        readonly property string diffSnippet: {
            if (!diffPrev || !diffPrev.unifiedDiff) return "";
            const lines = String(diffPrev.unifiedDiff).split("\n");
            const out = [];
            for (let i = 0; i < lines.length && out.length < 3; i++) {
                const ln = lines[i];
                if (ln.indexOf("---") === 0 || ln.indexOf("+++") === 0) continue;
                out.push(ln);
            }
            return out.join("\n");
        }

        Behavior on opacity {
            NumberAnimation { duration: 140 }
        }

        ColumnLayout {
            id: approvalLayout
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 12
            spacing: 8

            // Row 1: Pulsing dot + Tool/Workspace + Branch + Queue + HOST badge + Risk/Score + Focus hint
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 6

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    width: 8
                    height: 8
                    radius: 4
                    color: approvalCard.riskCol

                    SequentialAnimation on opacity {
                        running: root.showingApproval
                        loops: Animation.Infinite
                        alwaysRunToEnd: false
                        NumberAnimation { to: 0.35; duration: 650; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
                    }
                }

                Text {
                    text: approvalCard.req
                        ? ((approvalCard.req.toolName || "Tool") + " · " + (approvalCard.req.workspaceName || "CLI"))
                        : ""
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    Layout.maximumWidth: 220
                }

                Rectangle {
                    visible: !!(approvalCard.req && approvalCard.req.gitBranch)
                    implicitWidth: Math.min(100, apprBranchTxt.implicitWidth + 10)
                    implicitHeight: 18
                    radius: 5
                    clip: true
                    color: Theme.surfaceCard

                    Text {
                        id: apprBranchTxt
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, 90)
                        horizontalAlignment: Text.AlignHCenter
                        text: approvalCard.req && approvalCard.req.gitBranch ? String(approvalCard.req.gitBranch) : ""
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    visible: approvalCard.queueCount > 1
                    implicitWidth: apprQueueTxt.implicitWidth + 10
                    implicitHeight: 18
                    radius: 5
                    color: "#24ffffff"

                    Text {
                        id: apprQueueTxt
                        anchors.centerIn: parent
                        text: "1/" + approvalCard.queueCount
                        color: Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    visible: approvalCard.isBypassSandbox
                    implicitWidth: apprHostTxt.implicitWidth + 10
                    implicitHeight: 18
                    radius: 5
                    color: "#2cf38ba8"

                    Text {
                        id: apprHostTxt
                        anchors.centerIn: parent
                        text: "HOST"
                        color: Theme.red
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }

                Rectangle {
                    implicitWidth: apprRiskTxt.implicitWidth + 10
                    implicitHeight: 18
                    radius: 5
                    color: (approvalCard.riskLvl === "critical" || approvalCard.riskLvl === "high")
                        ? "#22f38ba8"
                        : (approvalCard.riskLvl === "medium" ? "#22f9e2af" : "#2289b4fa")

                    Text {
                        id: apprRiskTxt
                        anchors.centerIn: parent
                        text: approvalCard.riskLvl.toUpperCase() + (approvalCard.riskScore > 0 ? (" · " + approvalCard.riskScore) : "")
                        color: approvalCard.riskCol
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }
            }

            // Row 2: Tool summary & risk reasons
            ColumnLayout {
                Layout.fillWidth: true
                visible: approvalCard.toolSummary.length > 0 || approvalCard.riskReasonsText.length > 0
                spacing: 2

                Text {
                    visible: approvalCard.toolSummary.length > 0
                    Layout.fillWidth: true
                    text: approvalCard.toolSummary
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    maximumLineCount: 1
                    elide: Text.ElideRight
                }

                Text {
                    visible: approvalCard.riskReasonsText.length > 0
                    Layout.fillWidth: true
                    text: approvalCard.riskReasonsText
                    color: approvalCard.riskLvl === "medium" ? Theme.yellow : "#f5c2e7"
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }

            // Row 3: Multi-line command / diff preview card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: Math.min(92, previewCol.implicitHeight + 14)
                radius: 8
                clip: true
                color: "#3811111b"
                border.width: 1
                border.color: "#12ffffff"

                ColumnLayout {
                    id: previewCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    anchors.topMargin: 7
                    spacing: 4

                    Text {
                        Layout.fillWidth: true
                        text: approvalCard.bodyPreview
                        color: Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                        wrapMode: Text.WrapAnywhere
                        maximumLineCount: approvalCard.diffPrev ? 1 : 4
                        elide: Text.ElideRight
                    }

                    Text {
                        visible: approvalCard.diffPrev !== null
                        Layout.fillWidth: true
                        text: approvalCard.diffPrev
                            ? ("+" + (approvalCard.diffPrev.addedLines || 0) + " / -" + (approvalCard.diffPrev.removedLines || 0)
                                + (approvalCard.diffSnippet.length > 0 ? ("\n" + approvalCard.diffSnippet) : ""))
                            : ""
                        color: Theme.textSecondary
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                        wrapMode: Text.WrapAnywhere
                        maximumLineCount: 4
                        elide: Text.ElideRight
                    }
                }
            }

            // Row 4: 3 equal-width action buttons with global hotkey badges (Approve | Deny | Go to <App>)
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 8

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    implicitHeight: 28
                    radius: 8
                    color: apprApproveMouse.containsMouse ? "#40a6e3a1" : "#24a6e3a1"

                    Behavior on color { ColorAnimation { duration: 110 } }

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            text: "✓  Approve"
                            color: Theme.green
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }

                        Text {
                            text: "Super+↵"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: apprApproveMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: approvalCard.triggerOption(0)
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    implicitHeight: 28
                    radius: 8
                    color: apprDenyMouse.containsMouse ? "#40f38ba8" : "#24f38ba8"

                    Behavior on color { ColorAnimation { duration: 110 } }

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            text: "×  Deny"
                            color: Theme.red
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }

                        Text {
                            text: "Super+⌫"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: apprDenyMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: approvalCard.triggerOption(1)
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    implicitHeight: 28
                    radius: 8
                    color: apprGotoMouse.containsMouse ? "#2cffffff" : "#16ffffff"

                    Behavior on color { ColorAnimation { duration: 110 } }

                    RowLayout {
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, parent.width - 14)
                        spacing: 6

                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            text: "↗  " + approvalCard.gotoLabel
                            color: apprGotoMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: apprGotoMouse.containsMouse ? Font.DemiBold : Font.Medium
                            elide: Text.ElideRight
                        }

                        Text {
                            text: "Super+\\"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: apprGotoMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: approvalCard.triggerOption(2)
                    }
                }
            }
        }
    }

    // Variant 1g: Interactive Option Selector Card for live CLI/App `ask_question` prompts
    Item {
        id: questionCard
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.questionWidth
        height: questionLayout.implicitHeight + 24
        opacity: root.showingQuestion ? 1.0 : 0.0
        visible: opacity > 0.01
        enabled: root.showingQuestion

        readonly property var req: NovaDaemon.urgentQuestion
        readonly property var qList: (req && Array.isArray(req.questions)) ? req.questions : []
        readonly property int queueCount: NovaDaemon.pendingQuestions ? NovaDaemon.pendingQuestions.length : 0

        property string trackedReqId: ""
        property int currentStep: 0
        property int selectedIdx: 0
        property bool keyboardArmed: false
        property var collectedAnswers: []
        property var multiSelected: ({})

        readonly property string gotoLabel: {
            const _e = Hyprland.toplevels.values.length;
            return "Go to " + (SearchService.approvalSourceLabel(req) || "CLI");
        }
        readonly property var currentQ: (qList.length > 0 && currentStep < qList.length) ? qList[currentStep] : null
        readonly property var currentOptions: (currentQ && Array.isArray(currentQ.options)) ? currentQ.options : []
        readonly property bool isMulti: !!(currentQ && currentQ.isMultiSelect)
        readonly property int otherIdx: currentOptions.length
        readonly property int totalOptionCount: currentOptions.length + 1
        readonly property bool isOtherSelected: selectedIdx === otherIdx || currentOptions.length === 0
        readonly property bool hasCustomText: qCustomInput.text.trim().length > 0
        readonly property int selectedCount: {
            let n = 0;
            const keys = Object.keys(multiSelected);
            for (let i = 0; i < keys.length; i++) {
                if (multiSelected[keys[i]]) n += 1;
            }
            if (hasCustomText) n += 1;
            return n;
        }
        readonly property bool canSubmitMulti: selectedCount > 0

        Timer {
            id: questionArmTimer
            interval: 120
            repeat: false
            onTriggered: questionCard.keyboardArmed = true
        }

        function armKeyboard() {
            questionCard.keyboardArmed = false;
            questionArmTimer.restart();
            if (root.showingQuestion && IslandState.questionFocused) {
                root.focusQuestionHost();
            }
        }

        function armForStep() {
            questionCard.selectedIdx = 0;
            optFlick.contentY = 0;
            if (IslandState.questionFocused) {
                questionCard.armKeyboard();
            } else {
                questionArmTimer.stop();
                questionCard.keyboardArmed = false;
            }
        }

        function goBackStep() {
            if (questionCard.currentStep <= 0) return;
            questionCard.currentStep -= 1;
            questionCard.multiSelected = ({});
            qCustomInput.text = "";
            questionCard.armForStep();
        }

        function ensureOptionVisible(idx) {
            Qt.callLater(() => {
                const it = (idx === questionCard.otherIdx)
                    ? otherOptRow
                    : ((idx >= 0 && idx < optRepeater.count) ? optRepeater.itemAt(idx) : null);
                if (!it) return;
                const top = it.y;
                const bot = it.y + it.height;
                const viewTop = optFlick.contentY;
                const viewBot = viewTop + optFlick.height;
                const maxY = Math.max(0, optCol.implicitHeight - optFlick.height);
                if (top < viewTop) {
                    optFlick.contentY = Math.max(0, top - 4);
                } else if (bot > viewBot) {
                    optFlick.contentY = Math.min(maxY, bot - optFlick.height + 4);
                }
            });
        }

        onReqChanged: {
            const nextId = req ? String(req.id || "") : "";
            if (nextId !== trackedReqId) {
                trackedReqId = nextId;
                currentStep = 0;
                collectedAnswers = [];
                multiSelected = ({});
                qCustomInput.text = "";
                if (nextId.length > 0) {
                    armForStep();
                } else {
                    questionArmTimer.stop();
                    keyboardArmed = false;
                }
            }
        }

        function commitAnswer(answerText) {
            if (!req) return;
            const next = collectedAnswers.slice();
            next[currentStep] = String(answerText || "").trim();
            if (currentStep + 1 < qList.length) {
                collectedAnswers = next;
                currentStep += 1;
                multiSelected = ({});
                qCustomInput.text = "";
                armForStep();
            } else {
                SearchService.submitQuestionAnswers(req, next);
            }
        }

        function toggleMultiOption(idx) {
            const copy = Object.assign({}, multiSelected);
            copy[idx] = !copy[idx];
            multiSelected = copy;
        }

        function submitMulti() {
            const picked = [];
            for (let i = 0; i < currentOptions.length; i++) {
                if (multiSelected[i]) picked.push(String(currentOptions[i] || ""));
            }
            const extra = qCustomInput.text.trim();
            if (extra.length > 0) picked.push(extra);
            if (picked.length === 0) return;
            commitAnswer(picked.join(", "));
        }

        Behavior on opacity {
            NumberAnimation { duration: 140 }
        }

        // Absorb clicks on empty card padding so they don't fall through to the backdrop and unfocus
        MouseArea {
            anchors.fill: parent
            onClicked: mouse => mouse.accepted = true
        }

        ColumnLayout {
            id: questionLayout
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 12
            spacing: 8

            // Row 1: Header
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 6

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    width: 8
                    height: 8
                    radius: 4
                    color: Theme.accent

                    SequentialAnimation on opacity {
                        running: root.showingQuestion
                        loops: Animation.Infinite
                        alwaysRunToEnd: false
                        NumberAnimation { to: 0.35; duration: 650; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
                    }
                }

                Text {
                    text: questionCard.req
                        ? ("Question · " + (questionCard.req.workspaceName || "CLI"))
                        : ""
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    Layout.maximumWidth: 230
                }

                Rectangle {
                    visible: !!(questionCard.req && questionCard.req.gitBranch)
                    implicitWidth: Math.min(100, qBranchTxt.implicitWidth + 10)
                    implicitHeight: 18
                    radius: 5
                    clip: true
                    color: Theme.surfaceCard

                    Text {
                        id: qBranchTxt
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, 90)
                        horizontalAlignment: Text.AlignHCenter
                        text: questionCard.req && questionCard.req.gitBranch ? String(questionCard.req.gitBranch) : ""
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    visible: questionCard.qList.length > 1
                    implicitWidth: qStepTxt.implicitWidth + 10
                    implicitHeight: 18
                    radius: 5
                    color: "#22ffffff"

                    Text {
                        id: qStepTxt
                        anchors.centerIn: parent
                        text: "Q " + (questionCard.currentStep + 1) + "/" + questionCard.qList.length
                        color: Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }

                Rectangle {
                    visible: questionCard.queueCount > 1
                    implicitWidth: qQueueTxt.implicitWidth + 10
                    implicitHeight: 18
                    radius: 5
                    color: "#28f9e2af"

                    Text {
                        id: qQueueTxt
                        anchors.centerIn: parent
                        text: "1/" + questionCard.queueCount
                        color: Theme.yellow
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    visible: questionCard.isMulti
                    implicitWidth: qMultiTxt.implicitWidth + 10
                    implicitHeight: 18
                    radius: 5
                    color: Theme.surfaceCard

                    Text {
                        id: qMultiTxt
                        anchors.centerIn: parent
                        text: "MULTI"
                        color: Theme.cyan
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }

                Rectangle {
                    implicitWidth: qHintTxt.implicitWidth + 12
                    implicitHeight: 18
                    radius: 5
                    color: IslandState.questionFocused
                        ? (qHintMouse.containsMouse ? "#3889b4fa" : "#2489b4fa")
                        : (qHintMouse.containsMouse ? Theme.islandPillHover : "#22ffffff")

                    Text {
                        id: qHintTxt
                        anchors.centerIn: parent
                        text: !IslandState.questionFocused
                            ? "Super+↵ to answer"
                            : (questionCard.isOtherSelected
                                ? (questionCard.currentOptions.length > 0 ? "↑↓ · ↵ · Esc" : "↵ · Esc")
                                : (questionCard.isMulti ? "↑↓ · Space · ↵ · Esc" : "↑↓ · ↵ · Esc"))
                        color: IslandState.questionFocused ? Theme.accent : Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: qHintMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (IslandState.questionFocused) {
                                SearchService.yieldQuestionFocus();
                            } else {
                                SearchService.focusQuestionCard();
                            }
                        }
                    }
                }
            }

            // Row 2: Question prompt text
            Text {
                Layout.fillWidth: true
                text: questionCard.currentQ ? String(questionCard.currentQ.question || "Agent question") : ""
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.Medium
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
            }

            // Row 3: Scrollable full-width option selector list (with inline "Other" as last option)
            Flickable {
                id: optFlick
                visible: questionCard.currentQ !== null
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(240, optCol.implicitHeight)
                contentWidth: width
                contentHeight: optCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Column {
                    id: optCol
                    width: optFlick.width
                    spacing: 5

                    Repeater {
                        id: optRepeater
                        model: questionCard.currentOptions

                        delegate: Rectangle {
                            id: optRow
                            required property var modelData
                            required property int index
                            readonly property string labelText: String(optRow.modelData || "")
                            readonly property bool isRecommended: optRow.labelText.indexOf("(Recommended)") !== -1
                            readonly property bool isPicked: questionCard.isMulti && !!questionCard.multiSelected[optRow.index]
                            readonly property bool isFocused: questionCard.selectedIdx === optRow.index && IslandState.questionFocused

                            width: optCol.width
                            implicitHeight: optRowInner.implicitHeight + 14
                            radius: 8
                            color: optRow.isFocused
                                ? (optRow.isPicked ? "#36ffffff" : "#26ffffff")
                                : (optRow.isPicked
                                    ? "#2affffff"
                                    : (optRowMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard))
                            border.width: optRow.isFocused ? 1.5 : (optRow.isPicked ? 1 : 0)
                            border.color: optRow.isFocused ? "#cc89b4fa" : (optRow.isPicked ? "#48ffffff" : "transparent")

                            Behavior on color { ColorAnimation { duration: 110 } }
                            Behavior on border.color { ColorAnimation { duration: 110 } }

                            MouseArea {
                                id: optRowMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: {
                                    if (!questionCard.isOtherSelected) {
                                        questionCard.selectedIdx = optRow.index;
                                    }
                                }
                                onClicked: {
                                    questionCard.selectedIdx = optRow.index;
                                    if (questionCard.isMulti) {
                                        questionCard.toggleMultiOption(optRow.index);
                                    } else {
                                        questionCard.commitAnswer(optRow.labelText);
                                    }
                                }
                            }

                            RowLayout {
                                id: optRowInner
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 9
                                anchors.rightMargin: 10
                                spacing: 8

                                Rectangle {
                                    Layout.alignment: Qt.AlignVCenter
                                    width: 20
                                    height: 20
                                    radius: questionCard.isMulti ? 5 : 10
                                    color: optRow.isPicked ? Theme.accent : (optRow.isRecommended ? "#22ffffff" : "#1cffffff")
                                    border.width: (questionCard.isMulti && !optRow.isPicked) ? 1 : 0
                                    border.color: "#44cdd6f4"

                                    Text {
                                        anchors.centerIn: parent
                                        text: questionCard.isMulti ? (optRow.isPicked ? "✓" : "") : String(optRow.index + 1)
                                        color: optRow.isPicked ? "#11111b" : (optRow.isRecommended ? Theme.accent : Theme.textSecondary)
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: Font.Bold
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    text: optRow.labelText
                                    color: (optRow.isPicked || optRow.isRecommended) ? Theme.accent : Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: (optRow.isPicked || optRow.isRecommended || optRow.isFocused) ? Font.DemiBold : Font.Normal
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                }

                                Text {
                                    visible: optRow.isFocused
                                    Layout.alignment: Qt.AlignVCenter
                                    text: questionCard.isMulti ? "Space" : "↵"
                                    color: Theme.accent
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }
                        }
                    }

                    // Inline "Other" custom write-in option (always last option in the list)
                    Rectangle {
                        id: otherOptRow
                        readonly property bool isPicked: questionCard.isMulti && questionCard.hasCustomText
                        readonly property bool isFocused: questionCard.isOtherSelected && IslandState.questionFocused

                        width: optCol.width
                        implicitHeight: Math.max(34, otherRowInner.implicitHeight + 14)
                        radius: 8
                        color: otherOptRow.isFocused
                            ? (otherOptRow.isPicked ? "#36ffffff" : "#26ffffff")
                            : (otherOptRow.isPicked
                                ? "#2affffff"
                                : (otherRowMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard))
                        border.width: otherOptRow.isFocused ? 1.5 : (otherOptRow.isPicked ? 1 : 0)
                        border.color: otherOptRow.isFocused ? "#cc89b4fa" : (otherOptRow.isPicked ? "#48ffffff" : "transparent")

                        Behavior on color { ColorAnimation { duration: 110 } }
                        Behavior on border.color { ColorAnimation { duration: 110 } }

                        MouseArea {
                            id: otherRowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.IBeamCursor
                            onClicked: {
                                questionCard.selectedIdx = questionCard.otherIdx;
                                SearchService.focusQuestionCard();
                                Qt.callLater(() => qCustomInput.forceActiveFocus());
                            }
                        }

                        RowLayout {
                            id: otherRowInner
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 9
                            anchors.rightMargin: 10
                            spacing: 8

                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                width: 20
                                height: 20
                                radius: questionCard.isMulti ? 5 : 10
                                color: otherOptRow.isPicked ? Theme.accent : "#1cffffff"
                                border.width: (questionCard.isMulti && !otherOptRow.isPicked) ? 1 : 0
                                border.color: "#44cdd6f4"

                                Text {
                                    anchors.centerIn: parent
                                    text: questionCard.isMulti
                                        ? (otherOptRow.isPicked ? "✓" : "")
                                        : (questionCard.currentOptions.length > 0 ? String(questionCard.otherIdx + 1) : "✎")
                                    color: otherOptRow.isPicked
                                        ? "#11111b"
                                        : ((otherOptRow.isFocused || questionCard.hasCustomText) ? Theme.accent : Theme.textSecondary)
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                implicitHeight: 20

                                TextInput {
                                    id: qCustomInput
                                    anchors.fill: parent
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: Theme.textPrimary
                                    selectionColor: "#5589b4fa"
                                    selectedTextColor: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    clip: true

                                    onAccepted: {
                                        if (!questionCard.keyboardArmed) return;
                                        if (questionCard.isMulti) {
                                            questionCard.submitMulti();
                                        } else if (qCustomInput.text.trim().length > 0) {
                                            questionCard.commitAnswer(qCustomInput.text.trim());
                                        }
                                    }

                                    TapHandler {
                                        onPressedChanged: {
                                            if (pressed) {
                                                questionCard.selectedIdx = questionCard.otherIdx;
                                                SearchService.focusQuestionCard();
                                                Qt.callLater(() => qCustomInput.forceActiveFocus());
                                            }
                                        }
                                    }

                                    Keys.onPressed: event => {
                                        if (event.modifiers & Qt.MetaModifier) return;
                                        if ((event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) && questionCard.currentOptions.length > 0) {
                                            event.accepted = true;
                                            const total = questionCard.totalOptionCount;
                                            questionCard.selectedIdx = (questionCard.selectedIdx - 1 + total) % total;
                                            questionCard.ensureOptionVisible(questionCard.selectedIdx);
                                            root.focusQuestionHost();
                                        } else if ((event.key === Qt.Key_Down || event.key === Qt.Key_Tab) && questionCard.currentOptions.length > 0) {
                                            event.accepted = true;
                                            const total = questionCard.totalOptionCount;
                                            questionCard.selectedIdx = (questionCard.selectedIdx + 1) % total;
                                            questionCard.ensureOptionVisible(questionCard.selectedIdx);
                                            root.focusQuestionHost();
                                        } else if (event.key === Qt.Key_Escape) {
                                            event.accepted = true;
                                            SearchService.yieldQuestionFocus();
                                        }
                                    }
                                }

                                Text {
                                    visible: qCustomInput.text.length === 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    text: questionCard.currentOptions.length === 0
                                        ? "Type your answer…"
                                        : (questionCard.isMulti ? "Other — type custom answer…" : "Other — type your answer…")
                                    color: Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                visible: !questionCard.isMulti && questionCard.hasCustomText
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: qSendTxt.implicitWidth + 12
                                implicitHeight: 22
                                radius: 6
                                color: qSendMouse.containsMouse ? "#45a6e3a1" : "#2aa6e3a1"

                                Text {
                                    id: qSendTxt
                                    anchors.centerIn: parent
                                    text: "Send"
                                    color: Theme.green
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: qSendMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (qCustomInput.text.trim().length > 0) {
                                            questionCard.commitAnswer(qCustomInput.text.trim());
                                        }
                                    }
                                }
                            }

                            Text {
                                visible: otherOptRow.isFocused && (questionCard.isMulti || !questionCard.hasCustomText)
                                Layout.alignment: Qt.AlignVCenter
                                text: "↵"
                                color: Theme.accent
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }
            }

            // Row 5: Footer actions
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 6

                Rectangle {
                    visible: questionCard.qList.length > 1 && questionCard.currentStep > 0
                    implicitWidth: qBackTxt.implicitWidth + 12
                    implicitHeight: 26
                    radius: 7
                    color: qBackMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard

                    Text {
                        id: qBackTxt
                        anchors.centerIn: parent
                        text: "← Back"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: qBackMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: questionCard.goBackStep()
                    }
                }

                Rectangle {
                    visible: questionCard.isMulti
                    implicitWidth: qSubmitTxt.implicitWidth + 14
                    implicitHeight: 26
                    radius: 7
                    color: questionCard.canSubmitMulti
                        ? (qSubmitMouse.containsMouse ? "#45a6e3a1" : "#2aa6e3a1")
                        : Theme.surfaceCard

                    Text {
                        id: qSubmitTxt
                        anchors.centerIn: parent
                        text: ((questionCard.currentStep + 1 < questionCard.qList.length) ? "Next" : "Submit")
                            + (questionCard.selectedCount > 0 ? (" (" + questionCard.selectedCount + ")") : "")
                        color: questionCard.canSubmitMulti ? Theme.green : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: qSubmitMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: questionCard.canSubmitMulti ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: if (questionCard.canSubmitMulti) questionCard.submitMulti()
                    }
                }

                Rectangle {
                    implicitWidth: qCliRow.implicitWidth + 14
                    implicitHeight: 26
                    radius: 7
                    color: qCliMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard

                    RowLayout {
                        id: qCliRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: "↗ " + questionCard.gotoLabel
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }

                        Text {
                            text: "Super+\\"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: qCliMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (questionCard.req) SearchService.goToQuestionSource(questionCard.req)
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    implicitWidth: qSkipRow.implicitWidth + 14
                    implicitHeight: 26
                    radius: 7
                    color: qSkipMouse.containsMouse ? "#35f9e2af" : Theme.surfaceCard

                    RowLayout {
                        id: qSkipRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: "Skip"
                            color: qSkipMouse.containsMouse ? Theme.yellow : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }

                        Text {
                            text: "Super+⌫"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: qSkipMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (questionCard.req) SearchService.skipQuestion(questionCard.req)
                    }
                }
            }
        }
    }

    // Absorb clicks inside the expanded pill so they don't trigger backdrop dismiss
    MouseArea {
        anchors.fill: parent
        enabled: root.expanded
        onClicked: mouse => mouse.accepted = true
    }

    // Fixed-size expanded content stage (GPU layer composited only during motion for zero alpha-bleed)
    Item {
        id: expandedBody
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.expandedWidth
        height: root.expandedHeight
        opacity: 0.0
        visible: root.expanded || opacity > 0.01
        layer.enabled: opacity > 0.01 && opacity < 0.999
        layer.smooth: true

        NumberAnimation {
            id: expandedEnterAnim
            target: expandedBody
            property: "opacity"
            from: 0.0
            to: 1.0
            duration: Math.round(195 * root.animSlowMo)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.38, 0.0, 0.22, 1.0, 1.0, 1.0]
        }

        NumberAnimation {
            id: expandedExitAnim
            target: expandedBody
            property: "opacity"
            to: 0.0
            duration: Math.round(80 * root.animSlowMo)
            easing.type: Easing.OutCubic
        }

        function startExpandContent() {
            prewarmTimer.stop();
            revealLeadTimer.stop();
            expandedExitAnim.stop();
            expandedEnterAnim.stop();
            tabSwitchSizingTimer.stop();
            // Reset opacity and reveal flags BEFORE switching so a warm Loader never flashes
            expandedBody.opacity = 0.0;
            root.isTabSwitching = false;
            const targetTab = IslandState.activeTab;
            root.lastTabIndex = root.tabIndexFor(targetTab);
            root.pendingExpandReveal = true;
            root.revealLeadElapsed = false;

            const targetLoader = root.loaderForTab(targetTab);
            if (targetLoader && !targetLoader.active) {
                targetLoader.active = true;
            }
            if (targetLoader && targetLoader.status === Loader.Ready) {
                root.displayedTab = targetTab;
            }
            revealLeadTimer.restart();
            revealSafetyTimer.restart();
            root.tryStartExpandReveal();
            if (targetLoader && targetLoader.status === Loader.Ready) {
                Qt.callLater(() => {
                    if (root.expanded) root.handleSlotLoaded(targetLoader);
                });
            }
        }

        Connections {
            target: root
            function onExpandedChanged() {
                if (root.expanded) {
                    expandedBody.startExpandContent();
                } else {
                    revealLeadTimer.stop();
                    revealSafetyTimer.stop();
                    expandedEnterAnim.stop();
                    tabSwitchSizingTimer.stop();
                    root.pendingExpandReveal = false;
                    root.isTabSwitching = false;
                    expandedExitAnim.start();
                }
            }
        }

        // Expanded Pinned Top Tab Strip (7 centered tabs with gliding active pill)
        Item {
            id: tabHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: root.headerHeight

            Item {
                id: tabStripWrap
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 10
                width: tabRow.implicitWidth
                height: 28

                Row {
                    id: tabRow
                    anchors.fill: parent
                    spacing: 4

                    Repeater {
                        id: tabRepeater
                        model: root.tabMeta

                        delegate: Rectangle {
                            id: tabPill
                            required property var modelData
                            readonly property bool active: IslandState.activeTab === tabPill.modelData.id
                            readonly property bool navFocused: tabPill.active && IslandState.navZone === "main"
                            readonly property int badgeCount: {
                                if (tabPill.modelData.id === "agents") {
                                    return NovaDaemon.activeSessionCount;
                                }
                                if (tabPill.modelData.id === "system") {
                                    return NotifService.count + NovaDaemon.waitingCount;
                                }
                                return 0;
                            }
                            readonly property string displayLabel: (tabPill.modelData.id === "focus" && NovaDaemon.focusRunning)
                                ? NovaDaemon.focusTimeText
                                : tabPill.modelData.label

                            width: tabInner.implicitWidth + 12
                            height: 28
                            radius: 8
                            color: tabPill.navFocused
                                ? "#2effffff"
                                : (tabPill.active
                                    ? Theme.islandPill
                                    : (tabMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                            Behavior on color {
                                ColorAnimation { duration: 150 }
                            }

                            Rectangle {
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 2
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 16
                                height: 2
                                radius: 1
                                color: Theme.accent
                                opacity: tabPill.navFocused ? 1.0 : 0.0

                                Behavior on opacity {
                                    NumberAnimation { duration: 140 }
                                }
                            }

                            RowLayout {
                                id: tabInner
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: tabPill.modelData.icon
                                    color: tabPill.active
                                        ? Theme.accent
                                        : ((tabPill.modelData.id === "focus" && NovaDaemon.focusRunning) ? Theme.green : Theme.textSecondary)
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 12

                                    Behavior on color {
                                        ColorAnimation { duration: 140 }
                                    }
                                }

                                Text {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: tabPill.displayLabel
                                    color: tabPill.active ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: tabPill.active ? Font.DemiBold : Font.Medium

                                    Behavior on color {
                                        ColorAnimation { duration: 140 }
                                    }
                                }

                                Rectangle {
                                    visible: tabPill.badgeCount > 0
                                    Layout.alignment: Qt.AlignVCenter
                                    implicitWidth: Math.max(15, badgeTxt.implicitWidth + 6)
                                    implicitHeight: 15
                                    radius: 7.5
                                    color: (tabPill.modelData.id === "system" && NovaDaemon.waitingCount > 0) ? Theme.yellow : Theme.accent

                                    Text {
                                        id: badgeTxt
                                        anchors.centerIn: parent
                                        text: String(tabPill.badgeCount)
                                        color: "#11111b"
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                        font.weight: Font.Bold
                                    }
                                }
                            }

                            MouseArea {
                                id: tabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: IslandState.switchTab(tabPill.modelData.id)
                            }
                        }
                    }
                }
            }
        }

        // Persistent per-tab lazy cache (zero re-compilation, zero black flash on tab switch)
        Item {
            id: contentStage
            anchors.top: tabHeader.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom

            Repeater {
                id: tabSlots
                model: root.tabMeta

                delegate: Loader {
                    id: tabSlotLoader
                    required property var modelData
                    readonly property string slotTab: modelData.id
                    readonly property bool isDisplayed: root.displayedTab === slotTab && status === Loader.Ready

                    anchors.top: parent.top
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(root.maxWidth, (item && item.preferredWidth) ? item.preferredWidth : root.fallbackWidthForTab(slotTab))
                    height: item ? item.preferredHeight : root.fallbackHeightForTab(slotTab)
                    source: modelData.src
                    asynchronous: true
                    active: false
                    z: isDisplayed ? 2 : 1
                    opacity: isDisplayed ? 1.0 : 0.0
                    visible: active && opacity > 0.01
                    enabled: isDisplayed && root.expanded

                    Behavior on opacity {
                        NumberAnimation {
                            duration: root.isTabSwitching ? 120 : 0
                            easing.type: Easing.OutCubic
                        }
                    }

                    onStatusChanged: {
                        if (status === Loader.Error) {
                            console.warn("[NOVA] Tab failed to load:", slotTab, modelData.src);
                        } else if (status === Loader.Ready) {
                            if (slotTab === IslandState.activeTab) {
                                if (root.pendingExpandReveal) {
                                    root.tryStartExpandReveal();
                                } else {
                                    root.displayedTab = slotTab;
                                    Qt.callLater(() => root.handleSlotLoaded(tabSlotLoader));
                                }
                            }
                        }
                    }

                    onLoaded: root.handleSlotLoaded(tabSlotLoader)
                }
            }
        }
    }
}
