import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import "../../config"
import "../../services"
import "notch"

// Single morphing NOVA Island pill — orchestrates CollapsedPillBar, ToastPill,
// ApprovalCard, QuestionCard, IslandHeaderTabs, and the persistent 7-tab stage.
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
        { id: "search", icon: "", label: "Search", src: "SearchTab.qml" },
        { id: "agents", icon: "󰚩", label: "Agent",  src: "AgentsTab.qml" },
        { id: "chat",   icon: "󰭹", label: "Chat",   src: "ChatTab.qml" },
        { id: "system", icon: "󰒓", label: "System", src: "SystemTab.qml" },
        { id: "apps",   icon: "󱂬", label: "Monitor", src: "AppsTab.qml" },
        { id: "focus",  icon: "󱎫", label: "Focus",  src: "FocusTab.qml" },
        { id: "clip",   icon: "󰅍", label: "Clip",   src: "ClipboardTab.qml" }
    ]
    property string displayedTab: IslandState.activeTab
    property int lastTabIndex: 0
    property var lastTabSize: ({})
    property bool isTabSwitching: false
    property int _expandEpoch: 0
    property int _prewarmIdx: 0
    readonly property var _prewarmOrder: ["search", "system", "apps", "chat", "agents", "focus", "clip"]
    // 1-shot invisible GPU warm-paint pulse (uploads Canvas FBOs, shaders & glyph atlases once)
    property string _gpuWarmTab: ""
    property var _gpuWarmed: ({})
    property var _gpuWarmQueue: []
    readonly property bool _warmingGpu: !root.expanded && !root.keepContentAlive && root._readyForAnim && root._gpuWarmTab.length > 0
    // Lightweight expand/frame-jank telemetry (zero overhead when idle)
    property var _tabLoadStartMs: ({})
    property var _tabLoadMs: ({})
    property string _perfLastTab: ""
    property double _perfExpandStartMs: 0
    property real _perfLastExpandMs: 0
    property real _perfMaxFrameMs: 0
    property real _perfAvgFrameMs: 0
    property int _perfFrameCount: 0
    property int _perfJank16: 0
    property int _perfJank25: 0
    property real _perfFrameSumMs: 0
    property bool _perfActive: false

    function resetPerfProbe(tabId) {
        root._perfLastTab = String(tabId || "");
        root._perfExpandStartMs = Date.now();
        root._perfMaxFrameMs = 0;
        root._perfAvgFrameMs = 0;
        root._perfFrameCount = 0;
        root._perfJank16 = 0;
        root._perfJank25 = 0;
        root._perfFrameSumMs = 0;
        root._perfActive = true;
    }

    FrameAnimation {
        id: perfProbe
        running: root._perfActive && root.expanded
        onTriggered: {
            const ms = frameTime * 1000.0;
            root._perfFrameCount += 1;
            root._perfFrameSumMs += ms;
            if (ms > root._perfMaxFrameMs) root._perfMaxFrameMs = ms;
            root._perfAvgFrameMs = root._perfFrameSumMs / root._perfFrameCount;
            if (ms > 16.67) root._perfJank16 += 1;
            if (ms > 25.0) root._perfJank25 += 1;
        }
    }
    readonly property var activeLoader: (tabSlots.count > activeTabIndex && activeTabIndex >= 0) ? tabSlots.itemAt(activeTabIndex) : null
    readonly property int activeTabIndex: tabIndexFor(IslandState.activeTab)
    readonly property var displayedLoader: {
        const idx = tabIndexFor(root.displayedTab);
        return (tabSlots.count > idx && idx >= 0) ? tabSlots.itemAt(idx) : null;
    }

    // Staggered background pre-instantiation: warms all 7 tabs smoothly while closed so first expand has 0ms black wait
    Timer {
        id: prewarmTimer
        interval: 60
        running: true
        repeat: false
        onTriggered: {
            if (root._prewarmIdx >= root._prewarmOrder.length) return;
            if (root.expanded) {
                prewarmTimer.interval = 150;
                prewarmTimer.restart();
                return;
            }
            if (root._prewarmIdx > 0) {
                const prevLoader = root.loaderForTab(root._prewarmOrder[root._prewarmIdx - 1]);
                if (prevLoader && prevLoader.active && prevLoader.status === Loader.Loading) {
                    prewarmTimer.interval = 60;
                    prewarmTimer.restart();
                    return;
                }
            }
            const tabId = root._prewarmOrder[root._prewarmIdx];
            const loader = root.loaderForTab(tabId);
            if (loader && !loader.active) root.activateTabLoader(loader);
            root._prewarmIdx += 1;
            if (root._prewarmIdx < root._prewarmOrder.length) {
                prewarmTimer.interval = 80;
                prewarmTimer.restart();
            }
        }
    }

    function activateTabLoader(loader) {
        if (!loader || loader.active) return;
        if (root._tabLoadStartMs[loader.slotTab] === undefined) {
            const nextStarts = Object.assign({}, root._tabLoadStartMs);
            nextStarts[loader.slotTab] = Date.now();
            root._tabLoadStartMs = nextStarts;
        }
        loader.active = true;
    }

    function enqueueGpuWarm(tabId) {
        const id = String(tabId || "");
        if (!id || root._gpuWarmed[id] === true) return;
        if (root._gpuWarmTab === id || root._gpuWarmQueue.indexOf(id) !== -1) return;
        const nextQ = root._gpuWarmQueue.slice();
        nextQ.push(id);
        root._gpuWarmQueue = nextQ;
        root.kickNextGpuWarm();
    }

    function kickNextGpuWarm() {
        if (!root._readyForAnim || root.expanded || root.keepContentAlive) return;
        if (root._gpuWarmTab.length > 0 || root._gpuWarmQueue.length === 0) return;
        const nextQ = root._gpuWarmQueue.slice();
        while (nextQ.length > 0) {
            const cand = nextQ.shift();
            if (!cand || root._gpuWarmed[cand] === true) continue;
            const ld = root.loaderForTab(cand);
            if (ld && ld.status === Loader.Ready) {
                root._gpuWarmQueue = nextQ;
                root._gpuWarmTab = cand;
                gpuWarmTimer.restart();
                return;
            }
        }
        root._gpuWarmQueue = nextQ;
    }

    function pauseGpuWarm() {
        gpuWarmTimer.stop();
        if (root._gpuWarmTab.length > 0) {
            const interrupted = root._gpuWarmTab;
            root._gpuWarmTab = "";
            if (root._gpuWarmed[interrupted] !== true && root._gpuWarmQueue.indexOf(interrupted) === -1) {
                const nextQ = root._gpuWarmQueue.slice();
                nextQ.unshift(interrupted);
                root._gpuWarmQueue = nextQ;
            }
        }
    }

    Timer {
        id: gpuWarmTimer
        interval: 50
        repeat: false
        onTriggered: {
            const doneTab = root._gpuWarmTab;
            root._gpuWarmTab = "";
            if (doneTab.length > 0) {
                const nextWarmed = Object.assign({}, root._gpuWarmed);
                nextWarmed[doneTab] = true;
                root._gpuWarmed = nextWarmed;
            }
            root.kickNextGpuWarm();
        }
    }

    function recordTabSize(tabId, item) {
        if (!tabId || !item) return;
        const w = item.preferredWidth ? Number(item.preferredWidth) : root.fallbackWidthForTab(tabId);
        const h = item.preferredHeight ? Number(item.preferredHeight) : root.fallbackHeightForTab(tabId);
        if (w > 0 && h > 0) root.lastTabSize[tabId] = { w: w, h: h };
    }

    function loaderForTab(tabId) { return tabSlots.itemAt(tabIndexFor(tabId)); }
    function tabIndexFor(tabId) {
        for (let i = 0; i < tabMeta.length; i++) if (tabMeta[i].id === tabId) return i;
        return 0;
    }

    Timer {
        id: tabSwitchSizingTimer
        interval: 260
        onTriggered: {
            root.isTabSwitching = false;
            if (root._perfActive) {
                root._perfLastExpandMs = Math.max(0, Date.now() - root._perfExpandStartMs);
                root._perfActive = false;
            }
        }
    }

    function switchToActiveTab(newTab) {
        root.lastTabIndex = tabIndexFor(newTab);
        root.isTabSwitching = true;
        root.resetPerfProbe(newTab);
        tabSwitchSizingTimer.restart();

        const targetLoader = root.loaderForTab(newTab);
        if (!targetLoader) return;
        if (!targetLoader.active) root.activateTabLoader(targetLoader);
        if (targetLoader.status === Loader.Ready) {
            root.displayedTab = newTab;
            Qt.callLater(() => root.handleSlotLoaded(targetLoader));
        }
    }

    function handleSlotLoaded(loaderRef) {
        if (!loaderRef) return;
        if (loaderRef.item) {
            root.recordTabSize(loaderRef.slotTab, loaderRef.item);
            if ("panelWindow" in loaderRef.item) {
                loaderRef.item.panelWindow = root.panelWindow;
            }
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
        if (root.showingWallpaperPicker) {
            wallpaperNotchStrip.focusStrip();
            return;
        }
        if (!root.expanded) return;
        root.handleSlotLoaded(root.activeLoader);
    }

    function focusWallpaperStrip() {
        if (root.showingWallpaperPicker) {
            wallpaperNotchStrip.focusStrip();
        }
    }

    function stepWallpaperStrip(delta) {
        if (root.showingWallpaperPicker) {
            wallpaperNotchStrip.stepBy(delta);
        }
    }

    function debugIslandState() {
        const cur = root.activeLoader;
        return {
            open: !!root.expanded,
            activeTab: String(IslandState.activeTab || ""),
            displayedTab: String(root.displayedTab || ""),
            pendingExpandReveal: !!root.pendingExpandReveal,
            revealLeadElapsed: !!root.revealLeadElapsed,
            expandedBodyOpacity: Number(expandedBody.revealOpacity || 0),
            expandedBodyVisible: !!(root.expanded || expandedBody.revealOpacity > 0.01),
            activeLoaderNull: !cur,
            activeLoaderStatus: cur ? Number(cur.status) : -1,
            activeLoaderOpacity: cur ? Number(cur.opacity || 0) : -1,
            activeLoaderVisible: cur ? !!cur.visible : false,
            sizingLoaderNull: !root.sizingLoader,
            expandedWidth: Number(root.expandedWidth || 0),
            expandedHeight: Number(root.expandedHeight || 0),
            targetWidth: Number(root.targetWidth || 0),
            targetHeight: Number(root.targetHeight || 0),
            actualWidth: Math.round(Number(root.width || 0)),
            actualHeight: Math.round(Number(root.height || 0)),
            slotWidth: cur ? Math.round(Number(cur.width || 0)) : 0,
            slotHeight: cur ? Math.round(Number(cur.height || 0)) : 0,
            tabSlotsCount: Number(tabSlots.count || 0),
            prewarmIdx: Number(root._prewarmIdx || 0),
            wallpaper: wallpaperNotchStrip.debugStripMetrics(),
            perf: {
                lastTab: String(root._perfLastTab || ""),
                lastExpandMs: Math.round(Number(root._perfLastExpandMs || 0) * 10) / 10,
                maxFrameMs: Math.round(Number(root._perfMaxFrameMs || 0) * 10) / 10,
                avgFrameMs: Math.round(Number(root._perfAvgFrameMs || 0) * 10) / 10,
                frameCount: Number(root._perfFrameCount || 0),
                jank16: Number(root._perfJank16 || 0),
                jank25: Number(root._perfJank25 || 0),
                tabLoadMs: root._tabLoadMs,
                gpuWarmedCount: Object.keys(root._gpuWarmed).length
            }
        };
    }

    function tryStartExpandReveal() {
        const cur = root.loaderForTab(IslandState.activeTab);
        if (root.expanded && root.pendingExpandReveal && root.revealLeadElapsed && cur && cur.status === Loader.Ready && cur.slotTab === IslandState.activeTab) {
            revealSafetyTimer.stop();
            root.pendingExpandReveal = false;
            root.displayedTab = IslandState.activeTab;
            const epoch = root._expandEpoch;
            Qt.callLater(() => {
                if (!root.expanded || root._expandEpoch !== epoch) return;
                expandedEnterAnim.restart();
                root.handleSlotLoaded(root.loaderForTab(IslandState.activeTab));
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

    Timer {
        id: revealSafetyTimer
        interval: Math.round(650 * root.animSlowMo)
        repeat: false
        onTriggered: {
            if (!root.expanded || !root.pendingExpandReveal) return;
            const cur = root.loaderForTab(IslandState.activeTab);
            if (cur && !cur.active) root.activateTabLoader(cur);
            if (cur && cur.status !== Loader.Ready) {
                console.warn("[NOVA] Expand reveal fallback — tab status:", IslandState.activeTab, cur.status);
            }
            root.pendingExpandReveal = false;
            root.displayedTab = IslandState.activeTab;
            expandedEnterAnim.restart();
            const epoch = root._expandEpoch;
            Qt.callLater(() => {
                if (root.expanded && root._expandEpoch === epoch) {
                    root.handleSlotLoaded(root.loaderForTab(IslandState.activeTab));
                }
            });
        }
    }

    function focusNavHost() {
        Qt.callLater(() => {
            if (root.expanded && IslandState.navZone !== "content") navKeyHost.forceActiveFocus();
        });
    }

    function enterContent(initialText) {
        IslandState.navZone = "content";
        const ch = initialText || "";
        if (activeLoader && activeLoader.status === Loader.Ready && activeLoader.item && typeof activeLoader.item.focusContent === "function") {
            activeLoader.item.focusContent(ch);
        } else if (ch.length > 0) {
            root.pendingInputText += ch;
        }
    }

    function fallbackWidthForTab(tab) {
        const cached = root.lastTabSize[tab];
        if (cached && cached.w > 0) return cached.w;
        if (tab === "agents" || tab === "chat") return 920;
        if (tab === "clip") {
            const n = (ClipboardService.items || []).length;
            const cols = Math.max(3, Math.min(5, n));
            return cols * 164 + 20;
        }
        if (tab === "apps") return 1060;
        if (tab === "system") return 988;
        return 620;
    }

    function fallbackHeightForTab(tab) {
        if (tab === "agents") {
            if (AgentService.selectedSession) return 460;
            const hasChips = AgentService.sandboxEnabled
                || AgentService.selectedCustomAgent.length > 0
                || AgentService.asList(AgentService.extraDirs).length > 0;
            return hasChips ? 144 : 118;
        }
        if (tab === "chat") {
            const th = ChatService.activeThread;
            const msgs = (th && Array.isArray(th.messages)) ? th.messages : [];
            const tid = (th && th.id) ? String(th.id) : "";
            const streamingThis = ChatService.chatStreaming
                && (ChatService.streamingThreadId === "" || ChatService.streamingThreadId === tid);
            if (msgs.length > 0 || streamingThis) return 460;
            const hasNotice = ChatService.chatError.length > 0 || ChatService.memoryNotice.length > 0;
            const hasVoice = VoiceService.voiceState === "recording" || VoiceService.voiceState === "transcribing";
            const chrome = hasVoice ? 142 : 118;
            if (!hasNotice && !hasVoice) return chrome;
            return Math.min(460, chrome + (hasNotice ? 78 : 0));
        }
        const cached = root.lastTabSize[tab];
        if (cached && cached.h > 0) return cached.h;
        if (tab === "apps") return 540;
        if (tab === "system") return 370;
        if (tab === "clip") {
            const n = (ClipboardService.items || []).length;
            const cols = Math.max(3, Math.min(5, n));
            const rows = n > 0 ? Math.ceil(n / cols) : 0;
            return 96 + (rows === 0 ? 72 : Math.min(374, rows * 132));
        }
        if (tab === "focus") return 182;
        return 398;
    }

    function handleEscapeKey() {
        if (activeLoader && activeLoader.status === Loader.Ready
            && activeLoader.item
            && typeof activeLoader.item.handleEscape === "function"
            && activeLoader.item.handleEscape()) {
            return;
        }
        if (IslandState.navZone === "sub") IslandState.navZone = "main";
    }

    // ---- Pill state priority ----
    readonly property bool showingWallpaperPicker: !root.expanded && WallpaperService.pickerOpen
    readonly property bool showingCapturePicker: !root.expanded && !showingWallpaperPicker && CaptureService.phase === "picking"
    readonly property bool showingCapturePreview: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && CaptureService.phase === "preview"
    readonly property bool showingApproval: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && MissionControlService.urgentApproval !== null
    readonly property bool showingQuestion: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && MissionControlService.urgentQuestion !== null
    readonly property bool showingToast: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && NotifService.activeToast !== null
    readonly property bool showingWorkspace: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && !showingToast && IslandState.transientKind === "workspace"
    readonly property bool showingVolume: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && !showingToast && IslandState.transientKind === "volume"
    readonly property bool showingBrightness: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && !showingToast && IslandState.transientKind === "brightness"
    readonly property bool showingLayout: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && !showingToast && IslandState.transientKind === "layout"
    readonly property bool showingScreenRecording: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && CaptureService.phase === "recording"
    readonly property bool liveVoiceActive: VoiceService.voiceState === "live_talk" || VoiceService.voiceState === "live_translate"
    readonly property bool recordingVoiceActive: VoiceService.voiceState === "recording" || VoiceService.voiceState === "transcribing"
    readonly property bool showingLiveVoice: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && !showingScreenRecording && liveVoiceActive
    readonly property bool showingRecordingVoice: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && !showingScreenRecording && !showingLiveVoice && recordingVoiceActive
    readonly property bool showingVisualizer: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && !showingScreenRecording && !showingLiveVoice && !showingRecordingVoice && MediaViz.active && !AudioService.audioMuted
    readonly property bool showingIdle: !root.expanded && !showingWallpaperPicker && !showingCapturePicker && !showingCapturePreview && !showingApproval && !showingQuestion && !showingToast && !showingWorkspace && !showingVolume && !showingBrightness && !showingLayout && !showingScreenRecording && !showingLiveVoice && !showingRecordingVoice && !showingVisualizer

    readonly property bool hasUrgentAgent: MissionControlService.waitingCount > 0
    readonly property bool hasActiveAgent: MissionControlService.activeSessionCount > 0
    readonly property bool showAgentSummary: (hasUrgentAgent || hasActiveAgent) && MissionControlService.statusSummary.length > 0
    readonly property bool showFocusBadge: !showAgentSummary && FocusService.focusRunning

    // ---- Liquid sizing math ----
    readonly property int headerHeight: 30
    readonly property int foldedHeight: 26
    readonly property int transientHeight: 26
    readonly property int foldedWidth: collapsedBar.foldedWidth
    readonly property real notchCurveRadius: 18
    property real notchRadius: notchCurveRadius
    property real notchEarW: notchCurveRadius
    property real notchEarH: notchCurveRadius
    property bool _readyForAnim: false
    property bool _openingAnim: false

    readonly property int approvalWidth: Math.min(maxWidth, 580)
    readonly property int approvalHeight: approvalCard.cardHeight
    readonly property int questionWidth: Math.min(maxWidth, 580)
    readonly property int questionHeight: questionCard.cardHeight
    readonly property int toastWidth: Math.min(maxWidth, 400)
    readonly property string sizingTab: root.expanded ? IslandState.activeTab : root.displayedTab
    readonly property var sizingLoader: {
        const idx = tabIndexFor(root.sizingTab);
        return (tabSlots.count > idx && idx >= 0) ? tabSlots.itemAt(idx) : null;
    }
    readonly property bool sizingSlotReady: !!(sizingLoader && sizingLoader.status === Loader.Ready && sizingLoader.item !== null)
    readonly property int expandedWidth: Math.min(
        maxWidth,
        (sizingSlotReady && sizingLoader.item.preferredWidth)
            ? sizingLoader.item.preferredWidth
            : fallbackWidthForTab(root.sizingTab)
    )
    readonly property int expandedHeight: headerHeight + (
        sizingSlotReady
            ? sizingLoader.item.preferredHeight
            : fallbackHeightForTab(root.sizingTab)
    )

    readonly property real targetWidth: {
        if (expanded) return expandedWidth;
        if (showingWallpaperPicker) return Math.min(maxWidth, wallpaperNotchStrip.stripWidth);
        if (showingCapturePicker) return Math.min(maxWidth, captureNotchBar.pickerWidth);
        if (showingCapturePreview) return Math.min(maxWidth, captureNotchBar.previewWidth);
        if (showingApproval) return approvalWidth;
        if (showingQuestion) return questionWidth;
        if (showingToast) return toastWidth;
        if (showingWorkspace) return collapsedBar.wsCount <= Config.persistentWorkspaces ? foldedWidth : Math.max(foldedWidth, Math.round(collapsedBar.wsMorphImplicitWidth + 26));
        return foldedWidth;
    }
    readonly property real targetHeight: {
        if (expanded) return expandedHeight;
        if (showingWallpaperPicker) return wallpaperNotchStrip.stripHeight;
        if (showingCapturePicker) return captureNotchBar.pickerHeight;
        if (showingCapturePreview) return captureNotchBar.previewHeight;
        if (showingApproval) return approvalHeight;
        if (showingQuestion) return questionHeight;
        if (showingToast) return 58;
        if (showingWorkspace || showingVolume || showingBrightness || showingLayout) return transientHeight;
        return foldedHeight;
    }
    readonly property real targetRadius: expanded ? 16 : ((showingWallpaperPicker || showingCapturePicker || showingCapturePreview) ? 16 : ((showingApproval || showingQuestion) ? 15 : (showingToast ? 14 : (Config.enableTopBar ? 9 : 13))))

    Timer { id: openingAnimTimer; interval: Math.round(240 * root.animSlowMo); onTriggered: root._openingAnim = false }
    Timer { id: collapseTimer; interval: Math.round(260 * root.animSlowMo); onTriggered: { root.keepContentAlive = false; root.isTabSwitching = false; root.kickNextGpuWarm(); } }

    SequentialAnimation { id: widthSeq; PauseAnimation { id: widthPause; duration: 0 } NumberAnimation { id: widthAnim; target: root; property: "width"; easing.type: Easing.BezierSpline } }
    SequentialAnimation { id: heightSeq; PauseAnimation { id: heightPause; duration: 0 } NumberAnimation { id: heightAnim; target: root; property: "height"; easing.type: Easing.BezierSpline } }
    NumberAnimation { id: radiusAnim; target: root; property: "radius"; easing.type: Easing.BezierSpline }
    NumberAnimation { id: notchRadiusAnim; target: root; property: "notchRadius"; easing.type: Easing.BezierSpline }
    NumberAnimation { id: notchEarWAnim; target: root; property: "notchEarW"; easing.type: Easing.BezierSpline }
    NumberAnimation { id: notchEarHAnim; target: root; property: "notchEarH"; easing.type: Easing.BezierSpline }

    function animateAxis(seq, pauseObj, animObj, propName, targetVal, delayMs, dur, curve) {
        if (!root._readyForAnim) { root[propName] = targetVal; return; }
        if (seq.running && Math.abs(animObj.to - targetVal) < 0.5) return;
        if (!seq.running && Math.abs(root[propName] - targetVal) < 0.5) return;
        seq.stop();
        pauseObj.duration = Math.round(delayMs * root.animSlowMo);
        animObj.duration = Math.round(dur * root.animSlowMo);
        animObj.easing.bezierCurve = curve;
        animObj.to = targetVal;
        seq.start();
    }

    function animateGeometry(anim, propName, targetVal, dur, curve) {
        if (!root._readyForAnim) { root[propName] = targetVal; return; }
        if (anim.running && Math.abs(anim.to - targetVal) < 0.5) return;
        if (!anim.running && Math.abs(root[propName] - targetVal) < 0.5) return;
        anim.stop();
        anim.duration = Math.round(dur * root.animSlowMo);
        anim.easing.bezierCurve = curve;
        anim.to = targetVal;
        anim.start();
    }

    readonly property bool captureBarShown: root.showingCapturePicker || root.showingCapturePreview
    property bool _captureCollapsing: false
    Timer {
        id: captureCollapseTimer
        interval: Math.round(220 * root.animSlowMo)
        repeat: false
        onTriggered: root._captureCollapsing = false
    }
    onCaptureBarShownChanged: {
        if (root.captureBarShown) {
            captureCollapseTimer.stop();
            root._captureCollapsing = false;
        } else {
            root._captureCollapsing = true;
            captureCollapseTimer.restart();
        }
    }

    property bool _wallpaperCollapsing: false
    Timer {
        id: wallpaperCollapseTimer
        interval: Math.round(220 * root.animSlowMo)
        repeat: false
        onTriggered: root._wallpaperCollapsing = false
    }
    onShowingWallpaperPickerChanged: {
        if (root.showingWallpaperPicker) {
            wallpaperCollapseTimer.stop();
            root._wallpaperCollapsing = false;
        } else {
            root._wallpaperCollapsing = true;
            wallpaperCollapseTimer.restart();
        }
    }

    function geomTiming(axis) {
        const expanding = (root.expanded && (!root.keepContentAlive || root._openingAnim))
            || (root.captureBarShown && !root._captureCollapsing)
            || (root.showingWallpaperPicker && !root._wallpaperCollapsing);
        const collapsing = (!root.expanded && root.keepContentAlive)
            || (!root.captureBarShown && root._captureCollapsing)
            || (!root.showingWallpaperPicker && root._wallpaperCollapsing);
        if (expanding) {
            if (axis === "width")  return { delay: 0, dur: 220, curve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0] };
            if (axis === "height") return { delay: 0, dur: 220, curve: [0.30, 0.82, 0.26, 1.0, 1.0, 1.0] };
            return { delay: 0, dur: 220, curve: [0.24, 0.89, 0.25, 1.0, 1.0, 1.0] };
        }
        if (collapsing) {
            if (axis === "height") return { delay: 0, dur: 200, curve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0] };
            if (axis === "width")  return { delay: 0, dur: 200, curve: [0.30, 0.82, 0.26, 1.0, 1.0, 1.0] };
            return { delay: 0, dur: 200, curve: [0.24, 0.89, 0.25, 1.0, 1.0, 1.0] };
        }
        if (root.expanded) return { delay: 0, dur: 220, curve: [0.22, 0.90, 0.26, 1.0, 1.0, 1.0] };
        return { delay: 0, dur: 190, curve: [0.20, 0.92, 0.26, 1.0, 1.0, 1.0] };
    }

    onTargetWidthChanged:  { const t = root.geomTiming("width");  root.animateAxis(widthSeq, widthPause, widthAnim, "width", root.targetWidth, t.delay, t.dur, t.curve); }
    onTargetHeightChanged: { const t = root.geomTiming("height"); root.animateAxis(heightSeq, heightPause, heightAnim, "height", root.targetHeight, t.delay, t.dur, t.curve); }
    onTargetRadiusChanged: { const t = root.geomTiming("radius"); root.animateGeometry(radiusAnim, "radius", root.targetRadius, t.dur, t.curve); }

    onExpandedChanged: {
        if (expanded) {
            root.pauseGpuWarm();
            collapseTimer.stop();
            root._openingAnim = true;
            openingAnimTimer.restart();
            keepContentAlive = true;
            NotifService.dismissToast();
            if (IslandState.navZone !== "content") root.focusNavHost();
        } else {
            root._openingAnim = false;
            openingAnimTimer.stop();
            root.pendingInputText = "";
            collapseTimer.restart();
        }
    }

    Component.onCompleted: {
        root.width = root.targetWidth;
        root.height = root.targetHeight;
        root.radius = root.targetRadius;
        root.notchRadius = root.notchCurveRadius;
        root.notchEarW = root.notchCurveRadius;
        root.notchEarH = root.notchCurveRadius;
        root._readyForAnim = true;
        if (root.expanded) {
            root.keepContentAlive = true;
            root._openingAnim = true;
            openingAnimTimer.restart();
            NotifService.dismissToast();
            expandedBody.startExpandContent();
            if (IslandState.navZone !== "content") root.focusNavHost();
        } else {
            root.kickNextGpuWarm();
        }
    }

    Connections {
        target: Hyprland
        function onFocusedWorkspaceChanged() { IslandState.showTransient("workspace", 1450); }
    }

    Connections {
        target: IslandState
        function onActiveTabChanged() {
            root.lastTabIndex = root.tabIndexFor(IslandState.activeTab);
            if (!root.expanded) return;
            if (root.pendingExpandReveal) {
                root.displayedTab = IslandState.activeTab;
                const tl = root.loaderForTab(IslandState.activeTab);
                if (tl && !tl.active) root.activateTabLoader(tl);
                root.tryStartExpandReveal();
            } else {
                root.switchToActiveTab(IslandState.activeTab);
            }
        }
        function onNavZoneChanged() { if (IslandState.navZone !== "content") root.focusNavHost(); }
        function onOpenSerialChanged() { if (IslandState.navZone !== "content") root.focusNavHost(); }
    }

    // Single global Escape & Alt+1..7 / Alt+Arrow router when Island is expanded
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

    // Keyboard navigation host for Main Tabs & Sub-Tabs zones
    Item {
        id: navKeyHost
        focus: root.expanded && IslandState.navZone !== "content"
        Keys.onPressed: event => {
            const isPrintable = event.text
                && event.text.length === 1
                && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                && event.key !== Qt.Key_Space
                && event.key !== Qt.Key_Tab
                && event.key !== Qt.Key_Backspace
                && event.key !== Qt.Key_Delete
                && event.text >= " ";

            if (IslandState.navZone === "main") {
                if (event.key === Qt.Key_Left) { event.accepted = true; IslandState.stepMainTab(-1); }
                else if (event.key === Qt.Key_Right) { event.accepted = true; IslandState.stepMainTab(1); }
                else if (event.key === Qt.Key_Down) {
                    event.accepted = true;
                    if (IslandState.hasSubTabs(IslandState.activeTab)) IslandState.navZone = "sub";
                    else root.enterContent("");
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    event.accepted = true;
                    if (IslandState.activeTab === "system") IslandState.navZone = "sub";
                    else root.enterContent("");
                } else if (isPrintable && IslandState.activeTab !== "system") {
                    event.accepted = true;
                    root.enterContent(event.text);
                }
            } else if (IslandState.navZone === "sub") {
                if (event.key === Qt.Key_Left) {
                    event.accepted = true;
                    if (activeLoader && activeLoader.item && typeof activeLoader.item.stepSubTab === "function") activeLoader.item.stepSubTab(-1);
                } else if (event.key === Qt.Key_Right) {
                    event.accepted = true;
                    if (activeLoader && activeLoader.item && typeof activeLoader.item.stepSubTab === "function") activeLoader.item.stepSubTab(1);
                } else if (event.key === Qt.Key_Up) {
                    event.accepted = true;
                    IslandState.navZone = "main";
                } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    event.accepted = true;
                    if (IslandState.activeTab !== "system") root.enterContent("");
                } else if (isPrintable && IslandState.activeTab !== "system") {
                    event.accepted = true;
                    root.enterContent(event.text);
                }
            }
        }
    }

    // Publishes album-art palette to MediaViz
    MediaPalette { id: mediaPalette }

    y: Config.enableTopBar ? (baseTop + 3) : 0
    border.width: 0
    clip: true
    color: Config.enableTopBar ? Theme.glassPanel : "transparent"

    CollapsedPillBar {
        id: collapsedBar
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width
        expanded: root.expanded
        keepContentAlive: root.keepContentAlive
        captureCollapsing: root._captureCollapsing
        wallpaperCollapsing: root._wallpaperCollapsing
        animSlowMo: root.animSlowMo
        foldedHeight: root.foldedHeight
        transientHeight: root.transientHeight
        showingIdle: root.showingIdle
        showingVisualizer: root.showingVisualizer
        showingLiveVoice: root.showingLiveVoice
        showingRecordingVoice: root.showingRecordingVoice
        showingScreenRecording: root.showingScreenRecording
        showingWorkspace: root.showingWorkspace
        showingVolume: root.showingVolume
        showingBrightness: root.showingBrightness
        showingLayout: root.showingLayout
        hasUrgentAgent: root.hasUrgentAgent
        hasActiveAgent: root.hasActiveAgent
        showAgentSummary: root.showAgentSummary
        showFocusBadge: root.showFocusBadge
    }

    CaptureNotchBar {
        id: captureNotchBar
        showingPicker: root.showingCapturePicker
        showingPreview: root.showingCapturePreview
        animSlowMo: root.animSlowMo
    }

    WallpaperNotchStrip {
        id: wallpaperNotchStrip
        showing: root.showingWallpaperPicker
        animSlowMo: root.animSlowMo
    }

    ToastPill {
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(0, root.toastWidth - 22)
        shown: root.showingToast
        expanded: root.expanded
        animSlowMo: root.animSlowMo
    }

    ApprovalCard {
        id: approvalCard
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.approvalWidth
        shown: root.showingApproval
    }

    QuestionCard {
        id: questionCard
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.questionWidth
        panelWindow: root.panelWindow
        shown: root.showingQuestion
    }

    // Absorb clicks inside the expanded pill
    MouseArea {
        anchors.fill: parent
        enabled: root.expanded
        onClicked: mouse => mouse.accepted = true
    }

    // Fixed-size expanded content stage (GPU layer composited only during motion)
    Item {
        id: expandedBody
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.expandedWidth
        height: root.expandedHeight
        property real revealOpacity: 0.0
        opacity: root._warmingGpu ? 0.002 : expandedBody.revealOpacity
        visible: root.expanded || expandedBody.revealOpacity > 0.01 || root._warmingGpu

        NumberAnimation {
            id: expandedEnterAnim
            target: expandedBody
            property: "revealOpacity"
            from: 0.0
            to: 1.0
            duration: Math.round(195 * root.animSlowMo)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.38, 0.0, 0.22, 1.0, 1.0, 1.0]
            onStopped: {
                if (root._perfActive && root.expanded) {
                    root._perfLastExpandMs = Math.max(0, Date.now() - root._perfExpandStartMs);
                    root._perfActive = false;
                }
            }
        }
        NumberAnimation { id: expandedExitAnim; target: expandedBody; property: "revealOpacity"; to: 0.0; duration: Math.round(80 * root.animSlowMo); easing.type: Easing.OutCubic }

        function startExpandContent() {
            root.pauseGpuWarm();
            root._expandEpoch += 1;
            revealLeadTimer.stop();
            expandedExitAnim.stop(); expandedEnterAnim.stop();
            tabSwitchSizingTimer.stop();
            expandedBody.revealOpacity = 0.0;
            root.isTabSwitching = false;
            const targetTab = IslandState.activeTab;
            root.resetPerfProbe(targetTab);
            root.lastTabIndex = root.tabIndexFor(targetTab);
            root.displayedTab = targetTab;
            root.pendingExpandReveal = true;
            root.revealLeadElapsed = false;

            const targetLoader = root.loaderForTab(targetTab);
            if (targetLoader && !targetLoader.active) root.activateTabLoader(targetLoader);
            revealLeadTimer.restart();
            revealSafetyTimer.restart();
            root.tryStartExpandReveal();
            if (targetLoader && targetLoader.status === Loader.Ready) {
                const epoch = root._expandEpoch;
                Qt.callLater(() => {
                    if (root.expanded && root._expandEpoch === epoch) root.handleSlotLoaded(targetLoader);
                });
            }
        }

        Connections {
            target: root
            function onExpandedChanged() {
                if (root.expanded) {
                    expandedBody.startExpandContent();
                } else {
                    root._expandEpoch += 1;
                    revealLeadTimer.stop(); revealSafetyTimer.stop();
                    expandedEnterAnim.stop(); tabSwitchSizingTimer.stop();
                    root.pendingExpandReveal = false;
                    root.isTabSwitching = false;
                    root._perfActive = false;
                    expandedExitAnim.start();
                }
            }
        }

        IslandHeaderTabs {
            id: tabHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: root.headerHeight
            tabMeta: root.tabMeta
        }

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
                    readonly property bool isGpuWarming: root._warmingGpu && root._gpuWarmTab === slotTab && status === Loader.Ready

                    anchors.top: parent.top
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(root.maxWidth, (item && item.preferredWidth) ? item.preferredWidth : root.fallbackWidthForTab(slotTab))
                    height: item ? item.preferredHeight : root.fallbackHeightForTab(slotTab)
                    source: modelData.src
                    asynchronous: true
                    active: false
                    z: isDisplayed ? 2 : 1
                    opacity: (isDisplayed || isGpuWarming) ? 1.0 : 0.0
                    visible: active && (opacity > 0.01 || isGpuWarming)
                    enabled: isDisplayed && root.expanded

                    Behavior on opacity {
                        NumberAnimation {
                            duration: (root.expanded && expandedBody.revealOpacity > 0.05) ? 130 : 0
                            easing.type: Easing.OutCubic
                        }
                    }

                    onStatusChanged: {
                        if (status === Loader.Error) {
                            console.warn("[NOVA] Tab failed to load:", slotTab, modelData.src);
                            FaultGuard.reportFault("island:" + slotTab, "Tab failed to load: " + modelData.src, "deactivated_tab");
                            tabSlotLoader.active = false;
                            if (IslandState.activeTab === slotTab && root.expanded) {
                                IslandState.close();
                            }
                        } else if (status === Loader.Ready && slotTab === IslandState.activeTab) {
                            if (root.pendingExpandReveal) {
                                root.tryStartExpandReveal();
                            } else {
                                root.displayedTab = slotTab;
                                Qt.callLater(() => root.handleSlotLoaded(tabSlotLoader));
                            }
                        }
                    }

                    onActiveChanged: {
                        if (active && root._tabLoadStartMs[slotTab] === undefined) {
                            const nextStarts = Object.assign({}, root._tabLoadStartMs);
                            nextStarts[slotTab] = Date.now();
                            root._tabLoadStartMs = nextStarts;
                        }
                    }

                    onLoaded: {
                        if (root._tabLoadStartMs[slotTab] !== undefined && root._tabLoadMs[slotTab] === undefined) {
                            const nextLoads = Object.assign({}, root._tabLoadMs);
                            nextLoads[slotTab] = Math.max(0, Date.now() - root._tabLoadStartMs[slotTab]);
                            root._tabLoadMs = nextLoads;
                        }
                        root.recordTabSize(slotTab, item);
                        root.handleSlotLoaded(tabSlotLoader);
                        if (!root.expanded) root.enqueueGpuWarm(slotTab);
                    }
                }
            }
        }
    }
}
