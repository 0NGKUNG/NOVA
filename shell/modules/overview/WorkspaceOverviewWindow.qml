import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import "../../config"
import "../../components"
import "../../services"
import "../../utils/OverviewLogic.js" as OverviewLogic

// NOVA Visual Workspace Overview (lazy-loaded on WlrLayer.Overlay, 0 MB RAM when closed).
// Pure floating 3x3 workspace grid (1-9) over a soft dimmed scrim with matching
// diagonal wave appear & disappear animation (1 -> 2,4 -> 3,5,7 -> 6,8 -> 9).
PanelWindow {
    id: win

    color: "transparent"

    readonly property var targetMon: {
        const fm = Hyprland.focusedMonitor;
        if (fm) return fm;
        const list = Hyprland.monitors ? Hyprland.monitors.values : [];
        return (list && list.length > 0) ? list[0] : null;
    }

    screen: {
        const list = Quickshell.screens;
        const name = win.targetMon ? String(win.targetMon.name || "") : "";
        if (name) {
            for (let i = 0; i < list.length; i++) {
                if (list[i].name === name) return list[i];
            }
        }
        return list.length > 0 ? list[0] : null;
    }

    WlrLayershell.namespace: "nova-workspace-overview"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: focusCtrl.keyboardFocus
    exclusiveZone: -1

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    // 2-step Hyprland 0.57 focus release (OnDemand + emptyMask for 35ms -> None) prevents
    // refocusLastWindow() from focusing a stale window and snapping back to the old workspace.
    mask: Region {
        item: win.closing ? emptyMask : rootOverlay
    }

    Item {
        id: emptyMask
        width: 0
        height: 0
    }

    HyprlandFocusController {
        id: focusCtrl
        targetWindow: win
        focusItem: keyHost
        active: !win.closing
    }

    // HiDPI scale-aware logical monitor size so client at/size coordinates fill each card 1:1
    readonly property real monX: win.targetMon ? Number(win.targetMon.x || 0) : 0
    readonly property real monY: win.targetMon ? Number(win.targetMon.y || 0) : 0
    readonly property real monScale: {
        const m = win.targetMon;
        if (!m) return 1.0;
        const s = Number(m.scale || (m.lastIpcObject && m.lastIpcObject.scale) || 1.0);
        return (!isNaN(s) && s > 0) ? s : 1.0;
    }
    readonly property int monTransform: {
        const ipc = (win.targetMon && win.targetMon.lastIpcObject) ? win.targetMon.lastIpcObject : null;
        return ipc ? Math.floor(Number(ipc.transform || 0)) : 0;
    }
    readonly property var logicalMon: OverviewLogic.logicalMonitorSize(
        win.targetMon ? Number(win.targetMon.width || win.width || 1920) : (win.width || 1920),
        win.targetMon ? Number(win.targetMon.height || win.height || 1080) : (win.height || 1080),
        win.monScale,
        win.monTransform
    )
    readonly property real monW: win.logicalMon.w
    readonly property real monH: win.logicalMon.h
    readonly property real monAspect: Math.max(1.2, Math.min(2.4, win.monW / win.monH))

    readonly property int activeWsId: Hyprland.focusedWorkspace ? Number(Hyprland.focusedWorkspace.id || 0) : 1
    readonly property string wallpaperUrl: HyprlandService.wallpaperPath.length > 0
        ? ("file://" + HyprlandService.wallpaperPath)
        : ""
    readonly property size wallpaperSourceSize: Qt.size(
        Math.min(768, Math.max(256, Math.round(win.cardW * win.monScale))),
        Math.min(480, Math.max(160, Math.round(win.cardH * win.monScale)))
    )

    property bool entered: false
    property bool closing: !IslandState.overviewOpen
    property int _openedWsId: 0
    property int selectedWsIdx: 0
    property int selectedWinIdx: -1
    property int hoveredWsId: -1

    // Drag-and-drop state (window coordinates relative to rootOverlay)
    property bool dragging: false
    property string dragAddr: ""
    property string dragTitle: ""
    property string dragAppClass: ""
    property var dragWaylandHandle: null
    property int dragFromWsId: -1
    property real dragX: 0
    property real dragY: 0
    property int dropTargetWsId: -1
    property int fileDropTargetWsId: -1
    property var _cardRefs: ({})
    property var _dragCardRects: []

    readonly property int slotCount: 9
    readonly property int gridCols: 3
    readonly property int gridRows: 3
    readonly property int gridGap: 18

    // Pure 3x3 floating grid sizing (no header or footer chrome)
    // Fall back to monW/monH on Frame 0 before PanelWindow geometry settles to avoid double wallpaper decode
    readonly property int chromeH: win.gridGap * (win.gridRows - 1)
    readonly property real effWinW: win.width > 0 ? win.width : win.monW
    readonly property real effWinH: win.height > 0 ? win.height : win.monH
    readonly property real maxGridW: Math.min(Math.max(540, win.effWinW - 140), 1180)
    readonly property real maxGridH: Math.min(Math.max(380, win.effWinH - 110), 780)
    readonly property real availCardW: (win.maxGridW - win.gridGap * (win.gridCols - 1)) / win.gridCols
    readonly property real availCardH: (win.maxGridH - win.chromeH) / win.gridRows
    readonly property int cardW: Math.max(140, Math.floor(Math.min(win.availCardW, win.availCardH * win.monAspect)))
    readonly property int cardH: Math.max(96, Math.floor(win.cardW / win.monAspect))
    readonly property int panelW: win.cardW * win.gridCols + win.gridGap * (win.gridCols - 1)
    readonly property int panelH: win.chromeH + win.cardH * win.gridRows

    // Keep wsList frozen on close and structurally deduplicated so ScreencopyView
    // delegates never recreate during Super+1..9, scroll, no-op refreshes, or exit wave.
    property string _lastModelSig: ""
    property var _lastModel: ({ workspaces: [], totalWindows: 0, activeCount: 0 })
    readonly property var _liveModel: win.closing
        ? win._lastModel
        : OverviewLogic.buildFixedWorkspaces(
            [],
            Hyprland.toplevels ? Hyprland.toplevels.values : [],
            0,
            win.slotCount,
            ""
        )
    on_LiveModelChanged: {
        if (!win.closing && win._liveModel) {
            const sig = OverviewLogic.modelSignature(win._liveModel);
            if (sig !== win._lastModelSig || !win._lastModel.workspaces || win._lastModel.workspaces.length === 0) {
                win._lastModelSig = sig;
                win._lastModel = win._liveModel;
            }
        }
    }
    readonly property var wsList: win._lastModel.workspaces || []

    onActiveWsIdChanged: {
        if (!win.entered || win.closing) return;
        if (win._openedWsId <= 0) {
            win._openedWsId = win.activeWsId;
            return;
        }
        if (win.activeWsId >= 1 && win.activeWsId <= win.slotCount) {
            win.selectedWsIdx = win.activeWsId - 1;
            win.selectedWinIdx = -1;
        }
        if (win.activeWsId > 0 && win.activeWsId !== win._openedWsId) {
            win.closeAndDispatch(null);
        }
    }

    function beginClose() {
        if (win.closing) return;
        win.closing = true;
        focusCtrl.beginRelease();
        fileDropSwitchTimer.stop();
        win.fileDropTargetWsId = -1;
        if (win.dragging) win.endDrag(false);
    }

    function reopenDuringExit() {
        win.closing = false;
        win.entered = true;
        win._openedWsId = win.activeWsId;
        Hyprland.refreshToplevels();
        win.syncInitialSelection();
        focusCtrl.pulseOpen();
        keyHost.forceActiveFocus();
    }

    function closeAndDispatch(actionFn) {
        if (win.closing) return;
        win.beginClose();
        IslandState.closeOverview();
        if (typeof actionFn === "function") actionFn();
    }

    Connections {
        target: IslandState
        function onOverviewOpenChanged() {
            if (!IslandState.overviewOpen) {
                win.beginClose();
            } else if (win.closing) {
                win.reopenDuringExit();
            }
        }
    }

    function iconPathForClass(cls) {
        return StateUtils.iconPathForClass(cls);
    }

    function registerCard(wsId, item) {
        const key = String(wsId);
        if (item) win._cardRefs[key] = item;
        else delete win._cardRefs[key];
    }

    function snapshotCardRects() {
        const rects = [];
        for (let wsId = 1; wsId <= win.slotCount; wsId++) {
            const item = win._cardRefs[String(wsId)];
            if (!item) continue;
            const pt = item.mapToItem(rootOverlay, 0, 0);
            rects.push({ wsId: wsId, isNew: false, x: pt.x, y: pt.y, w: item.width, h: item.height });
        }
        win._dragCardRects = rects;
    }

    function findDropTarget(px, py) {
        const hit = OverviewLogic.hitWorkspaceCard(px, py, win._dragCardRects);
        return hit ? hit.wsId : -1;
    }

    function endDrag(commit) {
        if (!win.dragging) return;
        const addr = win.dragAddr;
        const fromWs = win.dragFromWsId;
        const toWs = win.dropTargetWsId;
        win.dragging = false;
        win.dragAddr = "";
        win.dragTitle = "";
        win.dragAppClass = "";
        win.dragWaylandHandle = null;
        win.dragFromWsId = -1;
        win.dropTargetWsId = -1;
        win._dragCardRects = [];
        if (commit && addr && toWs > 0 && toWs !== fromWs) {
            HyprlandService.dispatchMoveWindowToWorkspace(addr, toWs, true, true);
            refreshTimer.restart();
        }
    }

    function syncInitialSelection() {
        const list = win.wsList;
        let idx = 0;
        for (let i = 0; i < list.length; i++) {
            if (list[i].id === win.activeWsId) { idx = i; break; }
        }
        win.selectedWsIdx = list.length > 0 ? idx : -1;
        const wins = (list[idx] && list[idx].windows) ? list[idx].windows : [];
        win.selectedWinIdx = wins.length > 0 ? 0 : -1;
    }

    function activateSelection() {
        const list = win.wsList;
        if (win.selectedWsIdx < 0 || win.selectedWsIdx >= list.length) {
            win.closeAndDispatch(null);
            return;
        }
        const ws = list[win.selectedWsIdx];
        const wins = ws.windows || [];
        if (win.selectedWinIdx >= 0 && win.selectedWinIdx < wins.length) {
            const target = wins[win.selectedWinIdx];
            const addr = target.address;
            const wsId = ws.id;
            win.closeAndDispatch(() => HyprlandService.focusAddress(addr, wsId, true));
        } else {
            const wsId = ws.id;
            win.closeAndDispatch(() => HyprlandService.dispatchWorkspace(wsId));
        }
    }

    function closeSelectedWindow() {
        const list = win.wsList;
        if (win.selectedWsIdx < 0 || win.selectedWsIdx >= list.length) return;
        const wins = list[win.selectedWsIdx].windows || [];
        if (win.selectedWinIdx < 0 || win.selectedWinIdx >= wins.length) return;
        const target = wins[win.selectedWinIdx];
        if (!target || !target.address) return;
        HyprlandService.dispatchCloseAddress(target.address, true);
        refreshTimer.restart();
    }

    function cycleAllWindows(delta) {
        const list = win.wsList;
        const flat = [];
        let curPos = -1;
        for (let i = 0; i < list.length; i++) {
            const wins = list[i].windows || [];
            for (let j = 0; j < wins.length; j++) {
                if (i === win.selectedWsIdx && j === win.selectedWinIdx) curPos = flat.length;
                flat.push({ wsIdx: i, winIdx: j });
            }
        }
        if (flat.length === 0) {
            win.selectedWsIdx = OverviewLogic.stepGridSelection(win.slotCount, win.selectedWsIdx, win.gridCols, delta, 0);
            win.selectedWinIdx = -1;
            return;
        }
        const nextPos = curPos < 0
            ? (delta > 0 ? 0 : flat.length - 1)
            : ((curPos + delta) % flat.length + flat.length) % flat.length;
        win.selectedWsIdx = flat[nextPos].wsIdx;
        win.selectedWinIdx = flat[nextPos].winIdx;
    }

    Timer {
        id: refreshTimer
        interval: 85
        repeat: false
        onTriggered: {
            if (win.closing) return;
            Hyprland.refreshToplevels();
        }
    }

    Timer {
        id: fileDropSwitchTimer
        interval: 320
        repeat: false
        onTriggered: {
            const targetWs = win.fileDropTargetWsId;
            if (targetWs > 0) {
                win.closeAndDispatch(() => HyprlandService.dispatchWorkspace(targetWs));
            }
        }
    }

    Component.onCompleted: {
        win._openedWsId = win.activeWsId;
        win.entered = !win.closing;
        win._lastModelSig = OverviewLogic.modelSignature(win._liveModel);
        win._lastModel = win._liveModel;
        win.syncInitialSelection();
        if (!win.closing) {
            focusCtrl.pulseOpen();
            keyHost.forceActiveFocus();
        }
    }

    Item {
        id: rootOverlay
        anchors.fill: parent

        // Keyboard focus host (3x3 spatial arrows, Tab, 1-9 jump, Del, Enter, Esc)
        Item {
            id: keyHost
            focus: true
            Keys.onPressed: event => {
                if (win.closing) return;
                if (event.key === Qt.Key_Escape) {
                    if (win.dragging) win.endDrag(false);
                    else win.closeAndDispatch(null);
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    win.activateSelection();
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Left || event.key === Qt.Key_Right || event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
                    const dx = event.key === Qt.Key_Left ? -1 : (event.key === Qt.Key_Right ? 1 : 0);
                    const dy = event.key === Qt.Key_Up ? -1 : (event.key === Qt.Key_Down ? 1 : 0);
                    const nextWs = OverviewLogic.stepGridSelection(win.slotCount, win.selectedWsIdx, win.gridCols, dx, dy);
                    win.selectedWsIdx = nextWs;
                    const wins = (win.wsList[nextWs] && win.wsList[nextWs].windows) ? win.wsList[nextWs].windows : [];
                    win.selectedWinIdx = wins.length > 0 ? 0 : -1;
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Tab) {
                    win.cycleAllWindows(1);
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Backtab) {
                    win.cycleAllWindows(-1);
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Delete) {
                    win.closeSelectedWindow();
                    event.accepted = true;
                    return;
                }
                const noCtrlAlt = (event.modifiers & (Qt.ControlModifier | Qt.AltModifier)) === 0;
                if (noCtrlAlt && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                    const targetWs = event.key - Qt.Key_0;
                    win.closeAndDispatch(() => HyprlandService.dispatchWorkspace(targetWs));
                    event.accepted = true;
                    return;
                }
            }
        }

        // Smooth dimmed full-screen scrim (dims immediately on open, undims immediately on close)
        Rectangle {
            id: backdrop
            anchors.fill: parent
            opacity: (win.entered && !win.closing) ? 1.0 : 0.0
            color: Theme.alpha(Theme.glassPanel, 0.52)
            Behavior on opacity {
                NumberAnimation {
                    duration: win.closing ? 200 : 260
                    easing.type: Easing.OutQuad
                }
            }

            MouseArea {
                anchors.fill: parent
                enabled: !win.closing
                onClicked: win.closeAndDispatch(null)
            }
        }

        // Pure centered 3x3 floating workspace grid (no header, search, or footer UI)
        Grid {
            id: wsGrid
            anchors.centerIn: parent
            width: win.panelW
            height: win.panelH
            columns: win.gridCols
            rowSpacing: win.gridGap
            columnSpacing: win.gridGap

            Repeater {
                model: win.slotCount

                delegate: Item {
                    id: wsSlot
                    required property int index
                    readonly property int wsId: wsSlot.index + 1
                    readonly property string displayKey: String(wsSlot.wsId)
                    readonly property var wsData: (win.wsList && wsSlot.index < win.wsList.length) ? win.wsList[wsSlot.index] : null
                    readonly property bool isActiveWs: wsSlot.wsId === win.activeWsId
                    readonly property bool isSelectedWs: win.selectedWsIdx === wsSlot.index
                    readonly property bool isHoveredWs: wsBgMa.containsMouse || win.hoveredWsId === wsSlot.wsId
                    readonly property bool isFileDropTarget: win.fileDropTargetWsId === wsSlot.wsId
                    readonly property bool isDropTarget: (win.dragging && win.dropTargetWsId === wsSlot.wsId && win.dragFromWsId !== wsSlot.wsId) || wsSlot.isFileDropTarget
                    readonly property var wsWindows: (wsSlot.wsData && wsSlot.wsData.windows) ? wsSlot.wsData.windows : []
                    readonly property bool isEmpty: wsSlot.wsWindows.length === 0
                    // Diagonal index: 0 (1), 1 (2,4), 2 (3,5,7), 3 (6,8), 4 (9)
                    readonly property int waveDiag: Math.floor(wsSlot.index / win.gridCols) + (wsSlot.index % win.gridCols)
                    // Stagger ScreencopyView capture across the diagonal wave (active workspace captures immediately)
                    property bool captureReady: wsSlot.isActiveWs

                    Timer {
                        id: captureStaggerTimer
                        interval: Math.max(16, wsSlot.waveDiag * 26)
                        repeat: false
                        running: !wsSlot.isEmpty && !wsSlot.captureReady && !win.closing
                        onTriggered: wsSlot.captureReady = true
                    }

                    width: win.cardW
                    height: win.cardH
                    z: (wsSlot.isDropTarget || wsSlot.isHoveredWs) ? 20 : (wsSlot.isActiveWs ? 10 : 1)

                    Component.onCompleted: {
                        win.registerCard(wsSlot.wsId, wsSlot);
                        if (!win.closing) waveEnterAnim.start();
                    }
                    Component.onDestruction: win.registerCard(wsSlot.wsId, null)

                    Connections {
                        target: win
                        function onClosingChanged() {
                            if (win.closing) {
                                waveEnterAnim.stop();
                                waveExitAnim.restart();
                            } else {
                                waveExitAnim.stop();
                                waveEnterAnim.restart();
                            }
                        }
                    }

                    // Soft diagonal wave appear: 1 -> 2,4 -> 3,5,7 -> 6,8 -> 9
                    SequentialAnimation {
                        id: waveEnterAnim
                        PauseAnimation { duration: wsSlot.waveDiag * 22 }
                        ParallelAnimation {
                            NumberAnimation { target: cardMotion; property: "opacity"; to: 1.0; duration: 220; easing.type: Easing.OutQuad }
                            NumberAnimation { target: cardMotion; property: "scale"; to: 1.0; duration: 240; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 0.61, 0.36, 1.0, 1.0, 1.0] }
                            NumberAnimation { target: cardMotion; property: "yOffset"; to: 0; duration: 240; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 0.61, 0.36, 1.0, 1.0, 1.0] }
                        }
                    }

                    // Matching soft diagonal wave disappear: 1 -> 2,4 -> 3,5,7 -> 6,8 -> 9
                    SequentialAnimation {
                        id: waveExitAnim
                        PauseAnimation { duration: wsSlot.waveDiag * 22 }
                        ParallelAnimation {
                            NumberAnimation { target: cardMotion; property: "opacity"; to: 0.0; duration: 220; easing.type: Easing.OutQuad }
                            NumberAnimation { target: cardMotion; property: "scale"; to: 0.93; duration: 240; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 0.61, 0.36, 1.0, 1.0, 1.0] }
                            NumberAnimation { target: cardMotion; property: "yOffset"; to: 10; duration: 240; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 0.61, 0.36, 1.0, 1.0, 1.0] }
                        }
                    }

                    // Isolated motion container so hover scale & drop hit-testing stay independent of wave anim
                    Item {
                        id: cardMotion
                        anchors.fill: parent
                        opacity: 0.0
                        scale: 0.93
                        property real yOffset: 10
                        transform: Translate { y: cardMotion.yOffset }

                        ClippingRectangle {
                            id: wsCard
                            anchors.fill: parent
                            radius: Theme.radiusXl
                            color: Theme.glassPanel
                            opacity: wsSlot.isEmpty
                                ? ((wsSlot.isActiveWs || wsSlot.isHoveredWs || wsSlot.isSelectedWs || wsSlot.isDropTarget) ? 0.95 : 0.90)
                                : 1.0
                            Behavior on opacity { NumberAnimation { duration: 120 } }

                            // Single shared wallpaper texture across all 9 cards (dimmed via scrim when empty)
                            Image {
                                anchors.fill: parent
                                visible: win.wallpaperUrl.length > 0
                                source: win.wallpaperUrl
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                                smooth: true
                                sourceSize: win.wallpaperSourceSize
                            }

                            // Clean tonal scrim so empty cards look sleek and dimmed and occupied cards pop
                            Rectangle {
                                anchors.fill: parent
                                color: wsSlot.isDropTarget
                                    ? Theme.alpha(Theme.accent, 0.20)
                                    : Theme.alpha(
                                        Theme.glassPanel,
                                        wsSlot.isEmpty
                                            ? ((wsSlot.isActiveWs || wsSlot.isHoveredWs || wsSlot.isSelectedWs) ? 0.44 : 0.64)
                                            : (wsSlot.isActiveWs ? 0.08 : ((wsSlot.isHoveredWs || wsSlot.isSelectedWs) ? 0.14 : 0.20))
                                    )
                                Behavior on color { ColorAnimation { duration: 130 } }
                            }

                            // Click empty workspace card area -> play exit wave & switch
                            MouseArea {
                                id: wsBgMa
                                anchors.fill: parent
                                enabled: !win.closing
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: win.hoveredWsId = wsSlot.wsId
                                onExited: { if (win.hoveredWsId === wsSlot.wsId) win.hoveredWsId = -1; }
                                onClicked: {
                                    const targetWs = wsSlot.wsId;
                                    win.closeAndDispatch(() => HyprlandService.dispatchWorkspace(targetWs));
                                }
                            }

                            // External file drag hover-to-switch (hold a dragged file over a card for 320ms)
                            DropArea {
                                id: fileDropArea
                                anchors.fill: parent
                                enabled: !win.closing
                                z: 60

                                onEntered: drag => {
                                    if (!drag.hasUrls) {
                                        drag.accepted = false;
                                        return;
                                    }
                                    drag.acceptProposedAction();
                                    win.fileDropTargetWsId = wsSlot.wsId;
                                    fileDropSwitchTimer.restart();
                                }

                                onExited: {
                                    if (win.fileDropTargetWsId === wsSlot.wsId) {
                                        win.fileDropTargetWsId = -1;
                                        fileDropSwitchTimer.stop();
                                    }
                                }

                                onDropped: drop => {
                                    if (!drop.hasUrls) return;
                                    const targetWs = wsSlot.wsId;
                                    win.closeAndDispatch(() => HyprlandService.dispatchWorkspace(targetWs));
                                }
                            }

                            // Quiet centered numeral for empty workspaces
                            Text {
                                anchors.centerIn: parent
                                visible: wsSlot.isEmpty && !wsSlot.isDropTarget
                                z: 2
                                text: wsSlot.displayKey
                                color: Theme.alpha(
                                    Theme.textPrimary,
                                    (wsSlot.isActiveWs || wsSlot.isHoveredWs || wsSlot.isSelectedWs) ? 0.78 : 0.36
                                )
                                font.family: Theme.fontMono
                                font.pixelSize: 24
                                font.weight: Font.Medium
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }

                            // Centered floating frosted drop feedback pill
                            Rectangle {
                                anchors.centerIn: parent
                                visible: wsSlot.isDropTarget
                                z: 55
                                height: 28
                                width: dropPillTxt.implicitWidth + 24
                                radius: Theme.radiusPill
                                color: Theme.alpha(Theme.glassPanel, 0.88)

                                Text {
                                    id: dropPillTxt
                                    anchors.centerIn: parent
                                    text: wsSlot.isFileDropTarget
                                        ? "Hold to switch"
                                        : ("Move to " + wsSlot.displayKey)
                                    color: Theme.accent
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }

                            // Full-card proportional window previews (1:1 logical coordinates)
                            Item {
                                id: stage
                                anchors.fill: parent
                                anchors.margins: 7
                                visible: !wsSlot.isEmpty
                                z: 5

                                readonly property var laidOut: wsSlot.isEmpty
                                    ? []
                                    : OverviewLogic.computeMiniLayout(
                                        wsSlot.wsWindows,
                                        win.monX, win.monY, win.monW, win.monH,
                                        stage.width, stage.height, 5
                                    )

                                Repeater {
                                    model: stage.laidOut

                                    delegate: Item {
                                        id: winTile
                                        required property int index
                                        required property var modelData
                                        readonly property var wData: winTile.modelData.win
                                        readonly property bool isSelected: wsSlot.isSelectedWs && win.selectedWinIdx === winTile.index
                                        readonly property bool isHovered: tileMa.containsMouse || closeTileMa.containsMouse
                                        readonly property bool isBeingDragged: win.dragging && win.dragAddr === winTile.wData.address && winTile.wData.address.length > 0
                                        readonly property string iconSrc: win.iconPathForClass(winTile.wData.appClass)

                                        // Delay fallback icon 220ms so fast ScreencopyView frames never flash the icon
                                        property bool showFallback: false
                                        readonly property bool canCapture: !!winTile.wData.waylandHandle
                                            && winTile.wData.size[0] > 0 && winTile.wData.size[1] > 0
                                            && !(winTile.wData.appClass === "org.quickshell" && winTile.wData.title === "NOVA Settings")

                                        Timer {
                                            id: fallbackGraceTimer
                                            interval: 220
                                            repeat: false
                                            running: wsSlot.captureReady && !scView.hasContent && !win.closing
                                            onTriggered: {
                                                if (!scView.hasContent && !win.closing) {
                                                    winTile.showFallback = true;
                                                }
                                            }
                                        }

                                        x: winTile.modelData.x
                                        y: winTile.modelData.y
                                        width: winTile.modelData.w
                                        height: winTile.modelData.h
                                        z: (winTile.isSelected || winTile.isHovered) ? 40 : winTile.modelData.zOrder
                                        opacity: winTile.isBeingDragged ? 0.25 : 1.0
                                        Behavior on opacity { NumberAnimation { duration: 100 } }

                                        ClippingRectangle {
                                            anchors.fill: parent
                                            radius: Theme.radiusMd
                                            color: Theme.alpha(Theme.glassPanel, 0.78)

                                            ScreencopyView {
                                                id: scView
                                                anchors.fill: parent
                                                captureSource: (winTile.canCapture && (wsSlot.captureReady || scView.hasContent) && (win.entered || scView.hasContent)) ? winTile.wData.waylandHandle : null
                                                // Grab 1 sharp initial frame per window, then pause live GPU copying until hovered
                                                live: win.entered && !win.closing && winTile.canCapture
                                                    && (wsSlot.captureReady || scView.hasContent)
                                                    && (!scView.hasContent || wsSlot.isHoveredWs)
                                                paintCursor: false
                                                opacity: scView.hasContent ? 1.0 : 0.0
                                                constraintSize: Qt.size(
                                                    Math.min(448, Math.max(160, Math.round(winTile.width * win.monScale))),
                                                    Math.min(280, Math.max(100, Math.round(winTile.height * win.monScale)))
                                                )
                                                onHasContentChanged: {
                                                    if (scView.hasContent) winTile.showFallback = false;
                                                }
                                                onStopped: {
                                                    if (!scView.hasContent) winTile.showFallback = true;
                                                }
                                                Behavior on opacity { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                                            }

                                            // Fallback icon + class (shown only if no frame arrives within 220ms)
                                            Column {
                                                anchors.centerIn: parent
                                                opacity: (winTile.showFallback && !scView.hasContent) ? 1.0 : 0.0
                                                visible: opacity > 0.01
                                                spacing: 3
                                                Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                                                IconImage {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    width: Math.min(28, Math.max(16, Math.round(winTile.height * 0.34)))
                                                    height: width
                                                    source: (winTile.showFallback && !scView.hasContent) ? winTile.iconSrc : ""
                                                    visible: source.length > 0
                                                    smooth: true
                                                }

                                                Text {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    visible: winTile.height >= 44
                                                    width: Math.max(20, winTile.width - 10)
                                                    horizontalAlignment: Text.AlignHCenter
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                    text: winTile.wData.appClass || winTile.wData.title
                                                    color: Theme.textSecondary
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 9
                                                }
                                            }

                                            // Soft hover/selected glow wash
                                            Rectangle {
                                                anchors.fill: parent
                                                color: Theme.alpha(Theme.textPrimary, winTile.isHovered ? 0.11 : (winTile.isSelected ? 0.07 : 0.0))
                                                Behavior on color { ColorAnimation { duration: 90 } }
                                            }
                                        }

                                        // Click to focus, middle-click to close, drag for live mini ghost move
                                        MouseArea {
                                            id: tileMa
                                            anchors.fill: parent
                                            enabled: !win.closing
                                            hoverEnabled: true
                                            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                            cursorShape: winTile.isBeingDragged ? Qt.ClosedHandCursor : Qt.PointingHandCursor

                                            property real pressX: 0
                                            property real pressY: 0
                                            property bool didDrag: false

                                            onEntered: {
                                                if (!win.dragging && !win.closing) {
                                                    win.selectedWsIdx = wsSlot.index;
                                                    win.selectedWinIdx = winTile.index;
                                                    win.hoveredWsId = wsSlot.wsId;
                                                }
                                            }

                                            onExited: {
                                                if (!wsBgMa.containsMouse && win.hoveredWsId === wsSlot.wsId) {
                                                    win.hoveredWsId = -1;
                                                }
                                            }

                                            onPressed: mouse => {
                                                if (mouse.button === Qt.MiddleButton) return;
                                                tileMa.pressX = mouse.x;
                                                tileMa.pressY = mouse.y;
                                                tileMa.didDrag = false;
                                            }

                                            onPositionChanged: mouse => {
                                                if ((mouse.buttons & Qt.LeftButton) === 0) return;
                                                const dx = mouse.x - tileMa.pressX;
                                                const dy = mouse.y - tileMa.pressY;
                                                if (!tileMa.didDrag && (dx * dx + dy * dy) > 100) {
                                                    if (!winTile.wData.address) return;
                                                    win.snapshotCardRects();
                                                    tileMa.didDrag = true;
                                                    win.dragging = true;
                                                    win.dragAddr = winTile.wData.address;
                                                    win.dragTitle = winTile.wData.title;
                                                    win.dragAppClass = winTile.wData.appClass;
                                                    win.dragWaylandHandle = winTile.wData.waylandHandle;
                                                    win.dragFromWsId = wsSlot.wsId;
                                                }
                                                if (tileMa.didDrag) {
                                                    const pt = tileMa.mapToItem(rootOverlay, mouse.x, mouse.y);
                                                    win.dragX = pt.x;
                                                    win.dragY = pt.y;
                                                    win.dropTargetWsId = win.findDropTarget(pt.x, pt.y);
                                                }
                                            }

                                            onReleased: mouse => {
                                                if (mouse.button === Qt.MiddleButton) {
                                                    if (winTile.wData.address) {
                                                        HyprlandService.dispatchCloseAddress(winTile.wData.address, true);
                                                        refreshTimer.restart();
                                                    }
                                                    return;
                                                }
                                                if (tileMa.didDrag) {
                                                    tileMa.didDrag = false;
                                                    win.endDrag(true);
                                                    return;
                                                }
                                                const addr = winTile.wData.address;
                                                const targetWs = wsSlot.wsId;
                                                win.closeAndDispatch(() => HyprlandService.focusAddress(addr, targetWs, true));
                                            }

                                            onCanceled: {
                                                if (tileMa.didDrag) {
                                                    tileMa.didDrag = false;
                                                    win.endDrag(false);
                                                }
                                            }
                                        }

                                        // Hover-only crisp top-right close button
                                        Rectangle {
                                            anchors.top: parent.top
                                            anchors.right: parent.right
                                            anchors.margins: 4
                                            width: 16
                                            height: 16
                                            radius: Theme.radiusXs
                                            opacity: (!win.dragging && !win.closing && winTile.isHovered) ? 1.0 : 0.0
                                            visible: opacity > 0.01 && winTile.wData.address.length > 0
                                            color: closeTileMa.containsMouse ? Theme.dangerTint : Theme.alpha(Theme.glassPanel, 0.86)
                                            Behavior on opacity { NumberAnimation { duration: 90 } }
                                            Behavior on color { ColorAnimation { duration: 90 } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "×"
                                                color: closeTileMa.containsMouse ? Theme.red : Theme.textSecondary
                                                font.family: Theme.fontUI
                                                font.pixelSize: 11
                                            }

                                            MouseArea {
                                                id: closeTileMa
                                                anchors.fill: parent
                                                enabled: !win.closing
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    HyprlandService.dispatchCloseAddress(winTile.wData.address, true);
                                                    refreshTimer.restart();
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Single minimal top-left workspace pill on occupied cards only
                            Rectangle {
                                z: 50
                                visible: !wsSlot.isEmpty
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.topMargin: 8
                                anchors.leftMargin: 8
                                width: 20
                                height: 20
                                radius: Theme.radiusSm
                                color: wsSlot.isActiveWs
                                    ? Theme.accent
                                    : ((wsSlot.isSelectedWs || wsSlot.isHoveredWs)
                                        ? Theme.alpha(Theme.textPrimary, 0.90)
                                        : Theme.alpha(Theme.glassPanel, 0.72))
                                Behavior on color { ColorAnimation { duration: 110 } }

                                Text {
                                    anchors.centerIn: parent
                                    text: wsSlot.displayKey
                                    color: (wsSlot.isActiveWs || wsSlot.isSelectedWs || wsSlot.isHoveredWs)
                                        ? Theme.textOnAccent
                                        : Theme.textPrimary
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.weight: wsSlot.isActiveWs ? Font.Bold : Font.DemiBold
                                }
                            }
                        }
                    }
                }
            }
        }

        // Lazy-loaded miniature live ScreencopyView drag ghost (0 overhead unless dragging)
        Loader {
            id: dragGhostLoader
            z: 99
            active: win.dragging && !win.closing

            sourceComponent: ClippingRectangle {
                id: dragGhost
                width: 144
                height: 90
                radius: Theme.radiusMd
                color: Theme.alpha(Theme.glassPanel, 0.92)
                x: Math.max(8, Math.min(rootOverlay.width - width - 8, win.dragX - width * 0.5))
                y: Math.max(8, Math.min(rootOverlay.height - height - 8, win.dragY - height * 0.5))

                ScreencopyView {
                    id: ghostSc
                    anchors.fill: parent
                    captureSource: win.dragWaylandHandle
                    live: true
                    paintCursor: false
                    constraintSize: Qt.size(288, 180)
                }

                IconImage {
                    readonly property string ic: win.iconPathForClass(win.dragAppClass)
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -8
                    width: 24
                    height: 24
                    source: !ghostSc.hasContent ? ic : ""
                    visible: source.length > 0
                    smooth: true
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 22
                    color: Theme.alpha(Theme.glassPanel, 0.88)

                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        spacing: 5

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(20, parent.width - (dragDestLbl.visible ? (dragDestLbl.implicitWidth + 6) : 0))
                            text: win.dragTitle
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }

                        Text {
                            id: dragDestLbl
                            visible: win.dropTargetWsId > 0 && win.dropTargetWsId !== win.dragFromWsId
                            anchors.verticalCenter: parent.verticalCenter
                            text: "→ " + String(win.dropTargetWsId)
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.weight: Font.Bold
                        }
                    }
                }
            }
        }
    }
}
