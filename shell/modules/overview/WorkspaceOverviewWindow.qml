import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import "../../config"
import "../../services"
import "../../utils/OverviewLogic.js" as OverviewLogic

// NOVA Visual Workspace Overview (lazy-loaded on WlrLayer.Overlay, 0 MB RAM when closed).
// Compact centered floating frosted panel showing 10 workspaces in a 5x2 grid (1-5, 6-9, 0).
// HiDPI scale-aware logical coordinates + luminous borderless halos + live ScreencopyView drag ghost.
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
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusiveZone: -1

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    // HiDPI scale-aware logical monitor size so client at/size coordinates fill the entire card 1:1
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
    readonly property string layoutLabel: {
        const ipc = (Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.lastIpcObject)
            ? Hyprland.focusedWorkspace.lastIpcObject
            : null;
        const raw = ipc && ipc.tiledLayout ? String(ipc.tiledLayout).trim() : "";
        if (!raw) return "Dwindle";
        return raw.charAt(0).toUpperCase() + raw.slice(1);
    }
    readonly property string wallpaperUrl: HyprlandService.wallpaperPath.length > 0
        ? ("file://" + HyprlandService.wallpaperPath)
        : ""

    property string filterText: ""
    property int selectedWsIdx: 0
    property int selectedWinIdx: -1
    property var hoveredWin: null // { title, appClass, wsId, iconSrc }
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
    property var cardItems: ({})

    readonly property int slotCount: 10
    readonly property int gridCols: 5
    readonly property int gridRows: 2
    readonly property int gridGap: 14
    readonly property int panelPad: 20
    readonly property int headerH: 32
    readonly property int footerH: 28

    readonly property var overviewModel: OverviewLogic.buildFixedWorkspaces(
        Hyprland.workspaces ? Hyprland.workspaces.values : [],
        Hyprland.toplevels ? Hyprland.toplevels.values : [],
        win.activeWsId,
        win.slotCount,
        win.filterText
    )
    readonly property var wsList: win.overviewModel.workspaces || []

    // Currently inspected window for the live bottom inspector bar (hover takes priority over keyboard selection)
    readonly property var inspectedWin: {
        if (win.hoveredWin) return win.hoveredWin;
        const list = win.wsList;
        if (win.selectedWsIdx >= 0 && win.selectedWsIdx < list.length) {
            const ws = list[win.selectedWsIdx];
            const wins = ws.windows || [];
            if (win.selectedWinIdx >= 0 && win.selectedWinIdx < wins.length) {
                const w = wins[win.selectedWinIdx];
                return {
                    title: w.title,
                    appClass: w.appClass,
                    wsId: ws.id,
                    iconSrc: win.iconPathForClass(w.appClass)
                };
            }
        }
        return null;
    }

    // Airy centered 5x2 panel sizing matching logical monitor aspect ratio
    readonly property real maxPanelW: Math.min(Math.max(640, win.width - 72), 1368)
    readonly property int cardW: Math.max(120, Math.floor((win.maxPanelW - win.panelPad * 2 - win.gridGap * (win.gridCols - 1)) / win.gridCols))
    readonly property int cardH: Math.max(92, Math.floor(win.cardW / win.monAspect))
    readonly property int panelW: win.cardW * win.gridCols + win.gridGap * (win.gridCols - 1) + win.panelPad * 2
    readonly property int panelH: win.panelPad + win.headerH + 14 + win.cardH * win.gridRows + win.gridGap + 14 + win.footerH + (win.panelPad - 4)

    function iconPathForClass(cls) {
        const c = String(cls || "").trim();
        if (!c) return "";
        const entry = DesktopEntries.heuristicLookup(c);
        if (!entry || !entry.icon) return "";
        return Quickshell.iconPath(String(entry.icon), true) || "";
    }

    function registerCard(wsId, item) {
        const next = Object.assign({}, win.cardItems);
        if (item) next[String(wsId)] = item;
        else delete next[String(wsId)];
        win.cardItems = next;
    }

    function findDropTarget(px, py) {
        const rects = [];
        const list = win.wsList;
        for (let i = 0; i < list.length; i++) {
            const ws = list[i];
            const item = win.cardItems[String(ws.id)];
            if (!item) continue;
            const pt = item.mapToItem(rootOverlay, 0, 0);
            rects.push({ wsId: ws.id, isNew: false, x: pt.x, y: pt.y, w: item.width, h: item.height });
        }
        const hit = OverviewLogic.hitWorkspaceCard(px, py, rects);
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
        if (commit && addr && toWs > 0 && toWs !== fromWs) {
            HyprlandService.dispatchMoveWindowToWorkspace(addr, toWs, true);
            refreshTimer.restart();
        }
    }

    function syncInitialSelection() {
        const list = win.wsList;
        let idx = 0;
        for (let i = 0; i < list.length; i++) {
            if (list[i].isActive) { idx = i; break; }
        }
        win.selectedWsIdx = list.length > 0 ? idx : -1;
        const wins = (list[idx] && list[idx].windows) ? list[idx].windows : [];
        win.selectedWinIdx = wins.length > 0 ? 0 : -1;
    }

    function activateSelection() {
        const list = win.wsList;
        if (win.selectedWsIdx < 0 || win.selectedWsIdx >= list.length) {
            IslandState.closeOverview();
            return;
        }
        const ws = list[win.selectedWsIdx];
        const wins = ws.windows || [];
        if (win.selectedWinIdx >= 0 && win.selectedWinIdx < wins.length) {
            const target = wins[win.selectedWinIdx];
            HyprlandService.focusAddress(target.address, ws.id, true);
        } else {
            HyprlandService.dispatchWorkspace(ws.id);
        }
        IslandState.closeOverview();
    }

    function closeSelectedWindow() {
        const list = win.wsList;
        if (win.selectedWsIdx < 0 || win.selectedWsIdx >= list.length) return;
        const wins = list[win.selectedWsIdx].windows || [];
        if (win.selectedWinIdx < 0 || win.selectedWinIdx >= wins.length) return;
        const target = wins[win.selectedWinIdx];
        if (!target || !target.address) return;
        HyprlandService.dispatchCloseAddress(target.address);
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

    onFilterTextChanged: {
        const list = win.wsList;
        if (win.filterText.trim().length === 0) return;
        for (let i = 0; i < list.length; i++) {
            if (list[i].hasMatch) {
                win.selectedWsIdx = i;
                const wins = list[i].windows || [];
                let wi = -1;
                for (let j = 0; j < wins.length; j++) {
                    if (wins[j].matchesFilter) { wi = j; break; }
                }
                win.selectedWinIdx = wi;
                return;
            }
        }
        win.selectedWinIdx = -1;
    }

    Timer {
        id: refreshTimer
        interval: 85
        repeat: false
        onTriggered: {
            Hyprland.refreshWorkspaces();
            Hyprland.refreshToplevels();
        }
    }

    Component.onCompleted: {
        Hyprland.refreshWorkspaces();
        Hyprland.refreshToplevels();
        HyprlandService.refreshWallpaper(win.targetMon ? String(win.targetMon.name || "") : "");
        win.syncInitialSelection();
        chromeEnterAnim.start();
        keyHost.forceActiveFocus();
    }

    Item {
        id: rootOverlay
        anchors.fill: parent

        ParallelAnimation {
            id: chromeEnterAnim
            NumberAnimation { target: backdrop; property: "opacity"; to: 1.0; duration: 110; easing.type: Easing.OutCubic }
            NumberAnimation { target: panel; property: "opacity"; to: 1.0; duration: 145; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
            NumberAnimation { target: panel; property: "scale"; to: 1.0; duration: 145; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
        }

        // Keyboard focus host (5x2 spatial arrows, Tab, 1-9/0 jump, type-to-filter, Del, Enter, Esc)
        Item {
            id: keyHost
            focus: true
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Escape) {
                    if (win.dragging) win.endDrag(false);
                    else if (win.filterText.length > 0) win.filterText = "";
                    else IslandState.closeOverview();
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
                if (event.key === Qt.Key_Backspace) {
                    if (win.filterText.length > 0) {
                        win.filterText = win.filterText.slice(0, -1);
                    }
                    event.accepted = true;
                    return;
                }
                const noMods = (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) === 0;
                if (noMods && win.filterText.length === 0 && event.key >= Qt.Key_0 && event.key <= Qt.Key_9) {
                    const targetWs = event.key === Qt.Key_0 ? 10 : (event.key - Qt.Key_0);
                    HyprlandService.dispatchWorkspace(targetWs);
                    IslandState.closeOverview();
                    event.accepted = true;
                    return;
                }
                if (noMods && event.text && event.text.length === 1) {
                    const code = event.text.charCodeAt(0);
                    if (code >= 32 && code !== 127) {
                        win.filterText += event.text;
                        event.accepted = true;
                    }
                }
            }
        }

        // Soft dimmed backdrop (click outside panel to dismiss)
        Rectangle {
            id: backdrop
            anchors.fill: parent
            opacity: 0.0
            color: Theme.alpha(Theme.glassPanel, 0.54)

            MouseArea {
                anchors.fill: parent
                onClicked: IslandState.closeOverview()
            }
        }

        // Centered Floating Borderless Frosted Panel
        Rectangle {
            id: panel
            anchors.centerIn: parent
            width: win.panelW
            height: win.panelH
            radius: 16
            color: Theme.alpha(Theme.glassPanel, 0.94)
            opacity: 0.0
            scale: 0.97

            // Swallow clicks inside the panel so they don't dismiss via backdrop
            MouseArea {
                anchors.fill: parent
                onClicked: mouse => mouse.accepted = true
            }

            // Flat Top Header
            Item {
                id: panelHeader
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.topMargin: win.panelPad
                anchors.leftMargin: win.panelPad
                anchors.rightMargin: win.panelPad
                height: win.headerH

                // Left: Icon + Title + live layout/active/window meta
                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󱂬"
                        color: Theme.accent
                        font.family: Theme.fontIcon
                        font.pixelSize: 18
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Overview"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "·  " + win.layoutLabel
                            + "  ·  " + win.overviewModel.activeCount + " active"
                            + "  ·  " + win.overviewModel.totalWindows + (win.overviewModel.totalWindows === 1 ? " window" : " windows")
                        color: Theme.textSubtle
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                }

                // Right: Live type-to-filter indicator (discoverable at rest, lights up when typing)
                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰍉"
                        color: win.filterText.length > 0 ? Theme.accent : Theme.textMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                        Behavior on color { ColorAnimation { duration: 100 } }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: win.filterText.length > 0 ? win.filterText : "Type to filter"
                        color: win.filterText.length > 0 ? Theme.textPrimary : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: win.filterText.length > 0 ? Font.DemiBold : Font.Normal
                        Behavior on color { ColorAnimation { duration: 100 } }
                    }

                    Text {
                        visible: win.filterText.length > 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: "×"
                        color: clrFiltMa.containsMouse ? Theme.textPrimary : Theme.textSubtle
                        font.family: Theme.fontUI
                        font.pixelSize: 14

                        MouseArea {
                            id: clrFiltMa
                            anchors.fill: parent
                            anchors.margins: -4
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.filterText = ""
                        }
                    }
                }
            }

            // 5x2 Workspace Card Grid (1-5 top row, 6-9 & 0 bottom row)
            Grid {
                id: wsGrid
                anchors.top: panelHeader.bottom
                anchors.topMargin: 14
                anchors.left: parent.left
                anchors.leftMargin: win.panelPad
                columns: win.gridCols
                rowSpacing: win.gridGap
                columnSpacing: win.gridGap

                Repeater {
                    model: win.wsList

                    delegate: Item {
                        id: wsSlot
                        required property int index
                        required property var modelData
                        readonly property int wsId: wsSlot.modelData.id
                        readonly property string displayKey: wsSlot.modelData.displayKey
                        readonly property bool isActiveWs: !!wsSlot.modelData.isActive
                        readonly property bool isSelectedWs: win.selectedWsIdx === wsSlot.index
                        readonly property bool isHoveredWs: wsBgMa.containsMouse || win.hoveredWsId === wsSlot.wsId
                        readonly property bool isDropTarget: win.dragging && win.dropTargetWsId === wsSlot.wsId && win.dragFromWsId !== wsSlot.wsId
                        readonly property bool hasMatch: !!wsSlot.modelData.hasMatch
                        readonly property var wsWindows: wsSlot.modelData.windows || []
                        readonly property bool isEmpty: wsSlot.wsWindows.length === 0

                        width: win.cardW
                        height: win.cardH
                        opacity: (win.overviewModel.filtering && !wsSlot.hasMatch) ? 0.32 : 1.0
                        scale: (!win.dragging && (wsSlot.isHoveredWs || wsSlot.isDropTarget)) ? 1.018 : 1.0
                        z: (wsSlot.isDropTarget || wsSlot.isHoveredWs) ? 20 : (wsSlot.isActiveWs ? 10 : 1)
                        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                        Component.onCompleted: win.registerCard(wsSlot.wsId, wsSlot)
                        Component.onDestruction: win.registerCard(wsSlot.wsId, null)

                        // Borderless luminous outer halo (accent for active/drop, soft white for selected/hover)
                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: -3
                            radius: Theme.radiusMd + 3
                            color: wsSlot.isDropTarget
                                ? Theme.alpha(Theme.accent, 0.48)
                                : (wsSlot.isActiveWs
                                    ? Theme.alpha(Theme.accent, 0.34)
                                    : ((wsSlot.isSelectedWs || wsSlot.isHoveredWs)
                                        ? Theme.alpha(Theme.textPrimary, 0.16)
                                        : "transparent"))
                            Behavior on color { ColorAnimation { duration: 130 } }
                        }

                        ClippingRectangle {
                            id: wsCard
                            anchors.fill: parent
                            radius: Theme.radiusMd
                            color: Theme.surfaceCard

                            // Cached live desktop wallpaper shared across all 10 cards
                            Image {
                                anchors.fill: parent
                                visible: win.wallpaperUrl.length > 0
                                source: win.wallpaperUrl
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                                smooth: true
                                sourceSize: Qt.size(560, 350)
                            }

                            // Smart vibrancy scrim: occupied cards pop, empty cards rest calmly
                            Rectangle {
                                anchors.fill: parent
                                color: wsSlot.isDropTarget
                                    ? Theme.alpha(Theme.accent, 0.24)
                                    : Theme.alpha(
                                        Theme.glassPanel,
                                        wsSlot.isEmpty
                                            ? ((wsSlot.isActiveWs || wsSlot.isHoveredWs || wsSlot.isSelectedWs) ? 0.26 : 0.60)
                                            : (wsSlot.isActiveWs ? 0.04 : ((wsSlot.isHoveredWs || wsSlot.isSelectedWs) ? 0.14 : 0.24))
                                    )
                                Behavior on color { ColorAnimation { duration: 130 } }
                            }

                            // Click empty workspace card area -> switch to workspace
                            MouseArea {
                                id: wsBgMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: win.hoveredWsId = wsSlot.wsId
                                onExited: { if (win.hoveredWsId === wsSlot.wsId) win.hoveredWsId = -1; }
                                onClicked: {
                                    HyprlandService.dispatchWorkspace(wsSlot.wsId);
                                    IslandState.closeOverview();
                                }
                            }

                            // Subtle empty workspace watermark (+ Empty) or Drop label
                            Column {
                                anchors.centerIn: parent
                                visible: wsSlot.isEmpty || wsSlot.isDropTarget
                                z: wsSlot.isDropTarget ? 45 : 1
                                spacing: 2

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: wsSlot.isDropTarget ? "󰜄" : "+"
                                    color: wsSlot.isDropTarget
                                        ? Theme.textPrimary
                                        : Theme.alpha(Theme.textPrimary, (wsSlot.isActiveWs || wsSlot.isHoveredWs) ? 0.78 : 0.42)
                                    font.family: wsSlot.isDropTarget ? Theme.fontIcon : Theme.fontUI
                                    font.pixelSize: wsSlot.isDropTarget ? 20 : 16
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: wsSlot.isDropTarget ? "Drop to move" : "Empty"
                                    color: wsSlot.isDropTarget
                                        ? Theme.textPrimary
                                        : Theme.alpha(Theme.textPrimary, (wsSlot.isActiveWs || wsSlot.isHoveredWs) ? 0.72 : 0.38)
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: wsSlot.isDropTarget ? Font.DemiBold : Font.Normal
                                }
                            }

                            // Full-card proportional window previews (1:1 logical coordinates, 100% unobstructed)
                            Item {
                                id: stage
                                anchors.fill: parent
                                anchors.margins: 6
                                z: 5

                                readonly property var laidOut: OverviewLogic.computeMiniLayout(
                                    wsSlot.wsWindows,
                                    win.monX, win.monY, win.monW, win.monH,
                                    stage.width, stage.height, 4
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
                                        readonly property bool isSiblingHovered: win.hoveredWin !== null && win.hoveredWin.wsId === wsSlot.wsId && !winTile.isHovered
                                        readonly property bool isBeingDragged: win.dragging && win.dragAddr === winTile.wData.address && winTile.wData.address.length > 0
                                        readonly property string iconSrc: win.iconPathForClass(winTile.wData.appClass)

                                        x: winTile.modelData.x
                                        y: winTile.modelData.y
                                        width: winTile.modelData.w
                                        height: winTile.modelData.h
                                        z: (winTile.isSelected || winTile.isHovered) ? 40 : winTile.modelData.zOrder
                                        opacity: winTile.isBeingDragged
                                            ? 0.25
                                            : ((win.overviewModel.filtering && !winTile.wData.matchesFilter)
                                                ? 0.22
                                                : (winTile.isSiblingHovered ? 0.84 : 1.0))
                                        scale: (!win.dragging && winTile.isHovered) ? 1.03 : 1.0
                                        Behavior on opacity { NumberAnimation { duration: 100 } }
                                        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

                                        ClippingRectangle {
                                            anchors.fill: parent
                                            radius: Theme.radiusXs
                                            color: Theme.alpha(Theme.glassPanel, 0.84)

                                            ScreencopyView {
                                                id: scView
                                                anchors.fill: parent
                                                captureSource: winTile.wData.waylandHandle
                                                live: true
                                                paintCursor: false
                                                constraintSize: Qt.size(
                                                    Math.min(640, Math.max(160, Math.round(winTile.width * win.monScale))),
                                                    Math.min(400, Math.max(100, Math.round(winTile.height * win.monScale)))
                                                )
                                            }

                                            // Fallback icon + class when compositor has no frame yet
                                            Column {
                                                anchors.centerIn: parent
                                                visible: !scView.hasContent
                                                spacing: 3

                                                IconImage {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    width: Math.min(28, Math.max(16, Math.round(winTile.height * 0.34)))
                                                    height: width
                                                    visible: winTile.iconSrc.length > 0
                                                    source: winTile.iconSrc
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

                                            // Soft hover/selected glow wash (zero permanent title bar obstructing thumbnails)
                                            Rectangle {
                                                anchors.fill: parent
                                                color: Theme.alpha(Theme.textPrimary, winTile.isHovered ? 0.12 : (winTile.isSelected ? 0.08 : 0.0))
                                                Behavior on color { ColorAnimation { duration: 90 } }
                                            }
                                        }

                                        // Click to focus, middle-click to close, drag for live mini ghost move
                                        MouseArea {
                                            id: tileMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                            cursorShape: winTile.isBeingDragged ? Qt.ClosedHandCursor : Qt.PointingHandCursor

                                            property real pressX: 0
                                            property real pressY: 0
                                            property bool didDrag: false

                                            onEntered: {
                                                if (!win.dragging) {
                                                    win.selectedWsIdx = wsSlot.index;
                                                    win.selectedWinIdx = winTile.index;
                                                    win.hoveredWsId = wsSlot.wsId;
                                                    win.hoveredWin = {
                                                        title: winTile.wData.title,
                                                        appClass: winTile.wData.appClass,
                                                        wsId: wsSlot.wsId,
                                                        iconSrc: winTile.iconSrc
                                                    };
                                                }
                                            }

                                            onExited: {
                                                if (win.hoveredWin && win.hoveredWin.wsId === wsSlot.wsId && win.hoveredWin.title === winTile.wData.title && !closeTileMa.containsMouse) {
                                                    win.hoveredWin = null;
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
                                                        HyprlandService.dispatchCloseAddress(winTile.wData.address);
                                                        refreshTimer.restart();
                                                    }
                                                    return;
                                                }
                                                if (tileMa.didDrag) {
                                                    tileMa.didDrag = false;
                                                    win.endDrag(true);
                                                    return;
                                                }
                                                HyprlandService.focusAddress(winTile.wData.address, wsSlot.wsId, true);
                                                IslandState.closeOverview();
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
                                            opacity: (!win.dragging && winTile.isHovered) ? 1.0 : 0.0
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
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    HyprlandService.dispatchCloseAddress(winTile.wData.address);
                                                    refreshTimer.restart();
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Top-left workspace key pill (1-9, 0)
                            Rectangle {
                                z: 50
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.topMargin: 6
                                anchors.leftMargin: 6
                                width: 22
                                height: 22
                                radius: Theme.radiusSm
                                color: wsSlot.isActiveWs
                                    ? Theme.accent
                                    : ((wsSlot.isSelectedWs || wsSlot.isHoveredWs)
                                        ? Theme.alpha(Theme.textPrimary, 0.92)
                                        : Theme.alpha(Theme.glassPanel, 0.78))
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

                            // Top-right compact window count pill on occupied cards
                            Rectangle {
                                z: 50
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: 6
                                anchors.rightMargin: 6
                                height: 18
                                width: Math.max(18, wsCntTxt.implicitWidth + 10)
                                radius: Theme.radiusPill
                                color: Theme.alpha(Theme.glassPanel, 0.72)
                                opacity: (!wsSlot.isEmpty && !win.hoveredWin) ? 1.0 : ((wsSlot.isEmpty || (win.hoveredWin && win.hoveredWin.wsId !== wsSlot.wsId)) && !wsSlot.isEmpty ? 1.0 : 0.0)
                                visible: !wsSlot.isEmpty && opacity > 0.01
                                Behavior on opacity { NumberAnimation { duration: 90 } }

                                Text {
                                    id: wsCntTxt
                                    anchors.centerIn: parent
                                    text: String(wsSlot.wsWindows.length)
                                    color: Theme.textSecondary
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    font.weight: Font.DemiBold
                                }
                            }

                            // Sleek bottom active workspace accent bar
                            Rectangle {
                                z: 50
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 4
                                width: wsSlot.isActiveWs ? 38 : (wsSlot.isSelectedWs ? 22 : 0)
                                height: 3
                                radius: 1.5
                                color: wsSlot.isActiveWs ? Theme.accent : Theme.alpha(Theme.textPrimary, 0.72)
                                opacity: (wsSlot.isActiveWs || wsSlot.isSelectedWs) ? 1.0 : 0.0
                                Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                            }
                        }
                    }
                }
            }

            // Live Inspector Footer Bar (zero box-in-box nesting)
            Item {
                id: footerBar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: win.panelPad
                anchors.rightMargin: win.panelPad
                anchors.bottomMargin: win.panelPad - 6
                height: win.footerH

                // Left: Hovered / selected window identity
                Row {
                    anchors.left: parent.left
                    anchors.right: footerHints.left
                    anchors.rightMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    IconImage {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 16
                        visible: win.inspectedWin !== null && String(win.inspectedWin.iconSrc || "").length > 0
                        source: (win.inspectedWin && win.inspectedWin.iconSrc) ? win.inspectedWin.iconSrc : ""
                        smooth: true
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(parent.width - 140, implicitWidth)
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        text: {
                            if (win.inspectedWin) return String(win.inspectedWin.title || win.inspectedWin.appClass || "Window");
                            if (win.hoveredWsId > 0) return "Workspace " + win.hoveredWsId + "  ·  Empty — Click to switch";
                            return "Click any workspace or window to jump";
                        }
                        color: win.inspectedWin ? Theme.textPrimary : Theme.textSubtle
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: win.inspectedWin ? Font.DemiBold : Font.Normal
                    }

                    Text {
                        visible: win.inspectedWin !== null
                        anchors.verticalCenter: parent.verticalCenter
                        text: {
                            if (!win.inspectedWin) return "";
                            const cls = win.inspectedWin.appClass ? (String(win.inspectedWin.appClass) + "  ·  ") : "";
                            return cls + "WS " + win.inspectedWin.wsId;
                        }
                        color: Theme.textSubtle
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }

                // Right: Flat typographic shortcuts
                Row {
                    id: footerHints
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7

                    Repeater {
                        model: [
                            { key: "Click", label: "Switch" },
                            { key: "Drag",  label: "Move" },
                            { key: "Mid",   label: "Close" },
                            { key: "1–0",   label: "Jump" },
                            { key: "Esc",   label: "Close" }
                        ]
                        delegate: Row {
                            id: fHint
                            required property int index
                            required property var modelData
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Text {
                                visible: fHint.index > 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: "·"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: fHint.modelData.key
                                color: Theme.textPrimary
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: fHint.modelData.label
                                color: Theme.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                        }
                    }
                }
            }
        }

        // Miniature live ScreencopyView drag ghost (136x86 borderless card)
        ClippingRectangle {
            id: dragGhost
            z: 99
            visible: win.dragging
            width: 136
            height: 86
            radius: Theme.radiusMd
            color: Theme.alpha(Theme.glassPanel, 0.92)
            x: Math.max(8, Math.min(rootOverlay.width - width - 8, win.dragX - width * 0.5))
            y: Math.max(8, Math.min(rootOverlay.height - height - 8, win.dragY - height * 0.5))

            ScreencopyView {
                id: ghostSc
                anchors.fill: parent
                captureSource: win.dragging ? win.dragWaylandHandle : null
                live: win.dragging
                paintCursor: false
                constraintSize: Qt.size(272, 172)
            }

            IconImage {
                readonly property string ic: win.iconPathForClass(win.dragAppClass)
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -8
                width: 24
                height: 24
                visible: !ghostSc.hasContent && ic.length > 0
                source: ic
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
                        text: "→ " + (win.dropTargetWsId === 10 ? "0" : String(win.dropTargetWsId))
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
