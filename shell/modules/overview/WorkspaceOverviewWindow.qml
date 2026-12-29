import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import "../../config"
import "../../services"
import "../../utils/OverviewLogic.js" as OverviewLogic

// NOVA Visual Workspace Overview (lazy-loaded on WlrLayer.Overlay, 0 MB RAM when closed).
// Strictly borderless & flat (zero box-in-box nesting) per AGENTS.md:
//   - ScreencopyView live previews on active workspace; cached frame + IconImage fallback elsewhere
//   - Click window to jump, drag window across workspaces or onto +New to move silently
//   - Arrows / Tab / 1-9 / Del / Enter / Esc / live type-to-filter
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

    readonly property real monX: win.targetMon ? Number(win.targetMon.x || 0) : 0
    readonly property real monY: win.targetMon ? Number(win.targetMon.y || 0) : 0
    readonly property real monW: Math.max(1, win.targetMon ? Number(win.targetMon.width || win.width || 1920) : (win.width || 1920))
    readonly property real monH: Math.max(1, win.targetMon ? Number(win.targetMon.height || win.height || 1080) : (win.height || 1080))
    readonly property real monAspect: Math.max(1.0, Math.min(2.6, win.monW / win.monH))
    readonly property int activeWsId: Hyprland.focusedWorkspace ? Number(Hyprland.focusedWorkspace.id || 0) : 1

    property string filterText: ""
    property int selectedWsIdx: 0
    property int selectedWinIdx: -1

    // Drag-and-drop state (window coordinates relative to rootOverlay)
    property bool dragging: false
    property string dragAddr: ""
    property string dragTitle: ""
    property string dragAppClass: ""
    property int dragFromWsId: -1
    property real dragX: 0
    property real dragY: 0
    property int dropTargetWsId: -1
    property var cardItems: ({})

    readonly property var overviewModel: OverviewLogic.buildWorkspaces(
        Hyprland.workspaces ? Hyprland.workspaces.values : [],
        Hyprland.toplevels ? Hyprland.toplevels.values : [],
        win.activeWsId,
        Config.persistentWorkspaces,
        win.filterText
    )

    readonly property var wsList: win.overviewModel.workspaces || []
    readonly property bool showNewCard: win.filterText.trim().length === 0
    readonly property int totalCards: win.wsList.length + (win.showNewCard ? 1 : 0)

    // Responsive 2..3 column grid fitting 1..9 workspaces cleanly inside the viewport
    readonly property int gridCols: win.totalCards <= 2 ? Math.max(1, win.totalCards) : (win.totalCards <= 4 ? 2 : 3)
    readonly property int gridRows: Math.max(1, Math.ceil(win.totalCards / win.gridCols))
    readonly property int gridGap: 18
    readonly property int cardPad: 10
    readonly property int cardHdrH: 24
    readonly property real availW: Math.max(320, win.width - 96)
    readonly property real availH: Math.max(240, win.height - 140)
    readonly property real maxCardW: (availW - gridGap * (gridCols - 1)) / gridCols
    readonly property real maxCardH: (availH - gridGap * (Math.min(gridRows, 3) - 1)) / Math.min(gridRows, 3)
    readonly property real stageWFromH: Math.max(160, (maxCardH - cardHdrH - cardPad * 2) * win.monAspect)
    readonly property real stageWFromW: Math.max(160, maxCardW - cardPad * 2)
    readonly property int stageW: Math.max(180, Math.floor(Math.min(stageWFromW, stageWFromH, 460)))
    readonly property int stageH: Math.max(112, Math.floor(win.stageW / win.monAspect))
    readonly property int cardW: win.stageW + win.cardPad * 2
    readonly property int cardH: win.stageH + win.cardHdrH + win.cardPad * 2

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
        if (win.showNewCard) {
            const newId = win.overviewModel.nextEmptyWsId;
            const newItem = win.cardItems["new"];
            if (newItem) {
                const pt = newItem.mapToItem(rootOverlay, 0, 0);
                rects.push({ wsId: newId, isNew: true, x: pt.x, y: pt.y, w: newItem.width, h: newItem.height });
            }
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
        if (list.length === 0) return;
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
            const step = OverviewLogic.stepSelection(list, win.selectedWsIdx, win.selectedWinIdx, delta, 0);
            win.selectedWsIdx = step.wsIdx;
            win.selectedWinIdx = step.winIdx;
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
        if (list.length === 0) {
            win.selectedWsIdx = -1;
            win.selectedWinIdx = -1;
        } else {
            win.selectedWsIdx = 0;
            win.selectedWinIdx = (list[0].windows && list[0].windows.length > 0) ? 0 : -1;
        }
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
            NumberAnimation { target: contentStage; property: "opacity"; to: 1.0; duration: 150; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
            NumberAnimation { target: contentStage; property: "scale"; to: 1.0; duration: 150; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
            NumberAnimation { target: bottomDock; property: "opacity"; to: 1.0; duration: 120; easing.type: Easing.OutCubic }
        }

        // Keyboard focus host (type-to-filter, arrows, Tab, 1-9, Del, Enter, Esc)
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
                if (event.key === Qt.Key_Left) {
                    const s = OverviewLogic.stepSelection(win.wsList, win.selectedWsIdx, win.selectedWinIdx, -1, 0);
                    win.selectedWsIdx = s.wsIdx; win.selectedWinIdx = s.winIdx;
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Right) {
                    const s = OverviewLogic.stepSelection(win.wsList, win.selectedWsIdx, win.selectedWinIdx, 1, 0);
                    win.selectedWsIdx = s.wsIdx; win.selectedWinIdx = s.winIdx;
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Up) {
                    const s = OverviewLogic.stepSelection(win.wsList, win.selectedWsIdx, win.selectedWinIdx, 0, -1);
                    win.selectedWsIdx = s.wsIdx; win.selectedWinIdx = s.winIdx;
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Down) {
                    const s = OverviewLogic.stepSelection(win.wsList, win.selectedWsIdx, win.selectedWinIdx, 0, 1);
                    win.selectedWsIdx = s.wsIdx; win.selectedWinIdx = s.winIdx;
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
                if (noMods && win.filterText.length === 0 && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                    const targetWs = event.key - Qt.Key_0;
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

        // Borderless dark frosted backdrop (click empty area to dismiss)
        Rectangle {
            id: backdrop
            anchors.fill: parent
            opacity: 0.0
            color: Theme.alpha(Theme.glassPanel, 0.84)

            MouseArea {
                anchors.fill: parent
                onClicked: IslandState.closeOverview()
            }
        }

        // Main overview stage (top summary + centered workspace grid)
        Item {
            id: contentStage
            anchors.fill: parent
            opacity: 0.0
            scale: 0.975

            // Minimal flat top header
            Row {
                id: topHeader
                anchors.top: parent.top
                anchors.topMargin: 24
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 12

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: win.wsList.length + (win.wsList.length === 1 ? " workspace" : " workspaces")
                        + "  ·  " + win.overviewModel.totalWindows + (win.overviewModel.totalWindows === 1 ? " window" : " windows")
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 24
                    width: filterRow.implicitWidth + 16
                    radius: Theme.radiusPill
                    color: Theme.surfaceCard
                    visible: opacity > 0.01
                    opacity: win.filterText.length > 0 ? 1.0 : 0.0
                    Behavior on opacity { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    Row {
                        id: filterRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰍉"
                            color: Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 11
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: win.filterText
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "×"
                            color: clrFiltMa.containsMouse ? Theme.textPrimary : Theme.textSubtle
                            font.family: Theme.fontUI
                            font.pixelSize: 13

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
            }

            // Empty search result message
            Text {
                anchors.centerIn: parent
                visible: win.wsList.length === 0
                text: "No windows match \"" + win.filterText + "\""
                color: Theme.textSubtle
                font.family: Theme.fontUI
                font.pixelSize: 13
            }

            // Centered workspace grid (scrolls smoothly only when > 3 rows)
            Flickable {
                id: gridScroll
                anchors.top: topHeader.bottom
                anchors.topMargin: 20
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 52
                anchors.left: parent.left
                anchors.right: parent.right
                clip: true
                contentWidth: width
                contentHeight: Math.max(height, wsGrid.implicitHeight + 8)
                interactive: wsGrid.implicitHeight > height

                Grid {
                    id: wsGrid
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Math.max(0, (gridScroll.height - implicitHeight) * 0.5)
                    columns: win.gridCols
                    rowSpacing: win.gridGap
                    columnSpacing: win.gridGap

                    Repeater {
                        id: wsRepeater
                        model: win.wsList

                        delegate: Rectangle {
                            id: wsCard
                            required property int index
                            required property var modelData
                            readonly property int wsId: wsCard.modelData.id
                            readonly property bool isActiveWs: !!wsCard.modelData.isActive
                            readonly property bool isSelectedWs: win.selectedWsIdx === wsCard.index
                            readonly property bool isDropTarget: win.dragging && win.dropTargetWsId === wsCard.wsId && win.dragFromWsId !== wsCard.wsId
                            readonly property var wsWindows: wsCard.modelData.windows || []

                            width: win.cardW
                            height: win.cardH
                            radius: Theme.radiusLg
                            color: wsCard.isDropTarget
                                ? Theme.islandPillHover
                                : ((wsCard.isActiveWs || wsCard.isSelectedWs || wsBgMa.containsMouse)
                                    ? Theme.islandPill
                                    : Theme.surfaceCard)
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Component.onCompleted: win.registerCard(wsCard.wsId, wsCard)
                            Component.onDestruction: win.registerCard(wsCard.wsId, null)

                            // Click empty space on workspace card -> jump to workspace
                            MouseArea {
                                id: wsBgMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    HyprlandService.dispatchWorkspace(wsCard.wsId);
                                    IslandState.closeOverview();
                                }
                            }

                            // Flat header row
                            Item {
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.topMargin: 6
                                anchors.leftMargin: win.cardPad
                                anchors.rightMargin: win.cardPad
                                height: win.cardHdrH - 6

                                Row {
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 6

                                    Rectangle {
                                        visible: wsCard.isActiveWs
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 6
                                        height: 6
                                        radius: 3
                                        color: Theme.accent
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Workspace " + wsCard.wsId
                                        color: wsCard.isActiveWs || wsCard.isSelectedWs ? Theme.textPrimary : Theme.textSecondary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        font.weight: wsCard.isActiveWs ? Font.DemiBold : Font.Medium
                                    }
                                }

                                Text {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: wsCard.isDropTarget
                                        ? "Drop to move"
                                        : (wsCard.wsWindows.length > 0 ? String(wsCard.wsWindows.length) : "Empty")
                                    color: wsCard.isDropTarget ? Theme.textPrimary : Theme.textSubtle
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: wsCard.isDropTarget ? Font.DemiBold : Font.Normal
                                }
                            }

                            // Proportional mini-desktop stage
                            Item {
                                id: stage
                                anchors.top: parent.top
                                anchors.topMargin: win.cardHdrH + win.cardPad
                                anchors.left: parent.left
                                anchors.leftMargin: win.cardPad
                                width: win.stageW
                                height: win.stageH

                                readonly property var laidOut: OverviewLogic.computeMiniLayout(
                                    wsCard.wsWindows,
                                    win.monX, win.monY, win.monW, win.monH,
                                    win.stageW, win.stageH, 4
                                )

                                // Empty workspace hint glyph
                                Text {
                                    anchors.centerIn: parent
                                    visible: wsCard.wsWindows.length === 0
                                    text: wsCard.isDropTarget ? "󰜄" : "󰝣"
                                    color: wsCard.isDropTarget ? Theme.textPrimary : Theme.textDim
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 22
                                }

                                Repeater {
                                    model: stage.laidOut

                                    delegate: Item {
                                        id: winTile
                                        required property int index
                                        required property var modelData
                                        readonly property var wData: winTile.modelData.win
                                        readonly property bool isSelected: wsCard.isSelectedWs && win.selectedWinIdx === winTile.index
                                        readonly property bool isBeingDragged: win.dragging && win.dragAddr === winTile.wData.address && winTile.wData.address.length > 0
                                        readonly property string iconSrc: win.iconPathForClass(winTile.wData.appClass)

                                        x: winTile.modelData.x
                                        y: winTile.modelData.y
                                        width: winTile.modelData.w
                                        height: winTile.modelData.h
                                        z: winTile.isSelected ? 40 : winTile.modelData.zOrder
                                        opacity: winTile.isBeingDragged ? 0.35 : 1.0
                                        scale: (!win.dragging && (tileMa.containsMouse || winTile.isSelected)) ? 1.015 : 1.0
                                        Behavior on opacity { NumberAnimation { duration: 100 } }
                                        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

                                        ClippingRectangle {
                                            anchors.fill: parent
                                            radius: Theme.radiusSm
                                            color: Theme.alpha(Theme.glassPanel, 0.72)

                                            ScreencopyView {
                                                id: scView
                                                anchors.fill: parent
                                                captureSource: winTile.wData.waylandHandle
                                                live: wsCard.isActiveWs
                                                paintCursor: false
                                                constraintSize: Qt.size(
                                                    Math.max(120, Math.round(winTile.width)),
                                                    Math.max(80, Math.round(winTile.height))
                                                )

                                                // Wait until Wayland recording context mounts before one-shot capture
                                                Timer {
                                                    interval: 80
                                                    repeat: false
                                                    running: !scView.live && scView.captureSource !== null && !scView.hasContent
                                                    onTriggered: {
                                                        if (!scView.live && scView.captureSource !== null && !scView.hasContent) {
                                                            scView.captureFrame();
                                                        }
                                                    }
                                                }
                                            }

                                            // Fallback when compositor has no cached frame yet
                                            Column {
                                                anchors.centerIn: parent
                                                anchors.verticalCenterOffset: -6
                                                visible: !scView.hasContent
                                                spacing: 4

                                                IconImage {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    width: 28
                                                    height: 28
                                                    visible: winTile.iconSrc.length > 0
                                                    source: winTile.iconSrc
                                                    smooth: true
                                                }

                                                Text {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    width: Math.max(24, winTile.width - 12)
                                                    horizontalAlignment: Text.AlignHCenter
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                    text: winTile.wData.appClass || winTile.wData.title
                                                    color: Theme.textSecondary
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 10
                                                }
                                            }

                                            // Subtle bottom title strip
                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                height: 20
                                                color: Theme.alpha(Theme.glassPanel, 0.78)

                                                Row {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 6
                                                    anchors.rightMargin: 6
                                                    spacing: 5

                                                    IconImage {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 12
                                                        height: 12
                                                        visible: winTile.iconSrc.length > 0
                                                        source: winTile.iconSrc
                                                        smooth: true
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: Math.max(12, parent.width - (winTile.iconSrc.length > 0 ? 17 : 0))
                                                        text: winTile.wData.title
                                                        color: Theme.textPrimary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                        elide: Text.ElideRight
                                                        maximumLineCount: 1
                                                    }
                                                }
                                            }

                                            // Soft hover / keyboard-selected tonal wash
                                            Rectangle {
                                                anchors.fill: parent
                                                color: Theme.alpha(Theme.textPrimary, (winTile.isSelected || tileMa.containsMouse) ? 0.12 : 0.0)
                                                Behavior on color { ColorAnimation { duration: 100 } }
                                            }
                                        }

                                        // Click, middle-click close, and drag-to-move interaction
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
                                                    win.selectedWsIdx = wsCard.index;
                                                    win.selectedWinIdx = winTile.index;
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
                                                    win.dragFromWsId = wsCard.wsId;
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
                                                HyprlandService.focusAddress(winTile.wData.address, wsCard.wsId, true);
                                                IslandState.closeOverview();
                                            }

                                            onCanceled: {
                                                if (tileMa.didDrag) {
                                                    tileMa.didDrag = false;
                                                    win.endDrag(false);
                                                }
                                            }
                                        }

                                        // Hover-revealed close button (top-right corner)
                                        Rectangle {
                                            anchors.top: parent.top
                                            anchors.right: parent.right
                                            anchors.margins: 4
                                            width: 18
                                            height: 18
                                            radius: Theme.radiusXs
                                            opacity: (!win.dragging && (tileMa.containsMouse || closeTileMa.containsMouse)) ? 1.0 : 0.0
                                            visible: opacity > 0.01 && winTile.wData.address.length > 0
                                            color: closeTileMa.containsMouse ? Theme.dangerTint : Theme.alpha(Theme.glassPanel, 0.82)
                                            Behavior on opacity { NumberAnimation { duration: 90 } }
                                            Behavior on color { ColorAnimation { duration: 90 } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "×"
                                                color: closeTileMa.containsMouse ? Theme.red : Theme.textSecondary
                                                font.family: Theme.fontUI
                                                font.pixelSize: 12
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
                        }
                    }

                    // + New Workspace card (hidden while filtering)
                    Rectangle {
                        id: newWsCard
                        visible: win.showNewCard
                        readonly property int nextId: win.overviewModel.nextEmptyWsId
                        readonly property bool isDropTarget: win.dragging && win.dropTargetWsId === newWsCard.nextId

                        width: win.cardW
                        height: win.cardH
                        radius: Theme.radiusLg
                        color: newWsCard.isDropTarget
                            ? Theme.islandPillHover
                            : (newWsMa.containsMouse ? Theme.islandPill : Theme.alpha(Theme.surfaceCard, 0.50))
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Component.onCompleted: win.registerCard("new", newWsCard)
                        Component.onDestruction: win.registerCard("new", null)

                        Column {
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "󰐕"
                                color: newWsCard.isDropTarget || newWsMa.containsMouse ? Theme.textPrimary : Theme.textSubtle
                                font.family: Theme.fontIcon
                                font.pixelSize: 22
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: newWsCard.isDropTarget
                                    ? ("Move to Workspace " + newWsCard.nextId)
                                    : ("Workspace " + newWsCard.nextId)
                                color: newWsCard.isDropTarget || newWsMa.containsMouse ? Theme.textPrimary : Theme.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Medium
                            }
                        }

                        MouseArea {
                            id: newWsMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                HyprlandService.dispatchWorkspace(newWsCard.nextId);
                                IslandState.closeOverview();
                            }
                        }
                    }
                }
            }
        }

        // Floating drag ghost pill (borderless)
        Rectangle {
            id: dragGhost
            z: 99
            visible: win.dragging
            x: Math.max(8, Math.min(rootOverlay.width - width - 8, win.dragX - width * 0.5))
            y: Math.max(8, Math.min(rootOverlay.height - height - 8, win.dragY - height - 10))
            height: 30
            width: Math.min(280, dragGhostRow.implicitWidth + 20)
            radius: Theme.radiusMd
            color: Theme.alpha(Theme.glassPanel, 0.94)

            Row {
                id: dragGhostRow
                anchors.centerIn: parent
                spacing: 7

                IconImage {
                    readonly property string ic: win.iconPathForClass(win.dragAppClass)
                    anchors.verticalCenter: parent.verticalCenter
                    width: 14
                    height: 14
                    visible: ic.length > 0
                    source: ic
                    smooth: true
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(140, implicitWidth)
                    text: win.dragTitle
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    visible: win.dropTargetWsId > 0 && win.dropTargetWsId !== win.dragFromWsId
                    anchors.verticalCenter: parent.verticalCenter
                    text: "→ WS " + win.dropTargetWsId
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }
            }
        }

        // Slim flat bottom tip pill (no nested keycap boxes, matches capture HUD)
        Rectangle {
            id: bottomDock
            opacity: 0.0
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 18
            height: 24
            width: ovDockRow.implicitWidth + 20
            radius: Theme.radiusPill
            color: Theme.alpha(Theme.glassPanel, 0.88)

            Row {
                id: ovDockRow
                anchors.centerIn: parent
                spacing: 7

                Repeater {
                    model: [
                        { key: "Click", label: "Focus" },
                        { key: "Drag",  label: "Move" },
                        { key: "Type",  label: "Filter" },
                        { key: "1–9",   label: "Jump" },
                        { key: "Del",   label: "Close" },
                        { key: "Esc",   label: "Close" }
                    ]
                    delegate: Row {
                        id: ovHintEntry
                        required property int index
                        required property var modelData
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            visible: ovHintEntry.index > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: "·"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: ovHintEntry.modelData.key
                            color: Theme.textPrimary
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: ovHintEntry.modelData.label
                            color: Theme.textSubtle
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                        }
                    }
                }
            }
        }
    }
}
