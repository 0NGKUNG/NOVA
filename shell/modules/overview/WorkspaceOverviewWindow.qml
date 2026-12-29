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
// Strictly borderless & flat (zero box-in-box nesting) per AGENTS.md.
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

    readonly property int slotCount: 10
    readonly property int gridCols: 5
    readonly property int gridRows: 2
    readonly property int gridGap: 12
    readonly property int panelPad: 16
    readonly property int headerH: 34

    readonly property var overviewModel: OverviewLogic.buildFixedWorkspaces(
        Hyprland.workspaces ? Hyprland.workspaces.values : [],
        Hyprland.toplevels ? Hyprland.toplevels.values : [],
        win.activeWsId,
        win.slotCount,
        win.filterText
    )
    readonly property var wsList: win.overviewModel.workspaces || []

    // Exact centered 5x2 panel sizing matching monitor aspect ratio
    readonly property real maxPanelW: Math.min(Math.max(640, win.width - 64), 1340)
    readonly property int cardW: Math.max(120, Math.floor((win.maxPanelW - win.panelPad * 2 - win.gridGap * (win.gridCols - 1)) / win.gridCols))
    readonly property int cardH: Math.max(92, Math.floor(win.cardW / win.monAspect))
    readonly property int panelW: win.cardW * win.gridCols + win.gridGap * (win.gridCols - 1) + win.panelPad * 2
    readonly property int panelH: win.headerH + 10 + win.cardH * win.gridRows + win.gridGap + win.panelPad * 2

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

        // Lightly dimmed backdrop (click outside panel to dismiss)
        Rectangle {
            id: backdrop
            anchors.fill: parent
            opacity: 0.0
            color: Theme.alpha(Theme.glassPanel, 0.48)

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
            radius: Theme.radiusXl
            color: Theme.alpha(Theme.glassPanel, 0.94)
            opacity: 0.0
            scale: 0.97

            // Swallow clicks inside the panel so they don't dismiss via backdrop
            MouseArea {
                anchors.fill: parent
                onClicked: mouse => mouse.accepted = true
            }

            // Compact flat header row
            Item {
                id: panelHeader
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.topMargin: win.panelPad
                anchors.leftMargin: win.panelPad
                anchors.rightMargin: win.panelPad
                height: win.headerH

                // Left: Icon + Title + live layout/count subtitle + optional filter text
                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󱂬"
                        color: Theme.accent
                        font.family: Theme.fontIcon
                        font.pixelSize: 17
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1

                        Text {
                            text: "Overview"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }

                        Text {
                            text: win.layoutLabel + " layout  ·  "
                                + win.overviewModel.totalWindows + (win.overviewModel.totalWindows === 1 ? " window" : " windows")
                            color: Theme.textSubtle
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                        }
                    }

                    // Inline flat filter indicator (appears when typing)
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: win.filterText.length > 0
                        spacing: 5

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 16
                            color: Theme.alpha(Theme.textPrimary, 0.14)
                        }
                        Item { width: 2; height: 1 }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰍉"
                            color: Theme.accent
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

                // Right: Flat typographic shortcut hints (zero nested keycap boxes)
                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7

                    Repeater {
                        model: [
                            { key: "Click", label: "Switch" },
                            { key: "Drag",  label: "Move" },
                            { key: "1–0",   label: "Jump" },
                            { key: "Esc",   label: "Close" }
                        ]
                        delegate: Row {
                            id: hdrHint
                            required property int index
                            required property var modelData
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Text {
                                visible: hdrHint.index > 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: "·"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: hdrHint.modelData.key
                                color: Theme.textPrimary
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: hdrHint.modelData.label
                                color: Theme.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                        }
                    }
                }
            }

            // 5x2 Workspace Card Grid (1-5 top row, 6-9 & 0 bottom row)
            Grid {
                id: wsGrid
                anchors.top: panelHeader.bottom
                anchors.topMargin: 10
                anchors.left: parent.left
                anchors.leftMargin: win.panelPad
                columns: win.gridCols
                rowSpacing: win.gridGap
                columnSpacing: win.gridGap

                Repeater {
                    model: win.wsList

                    delegate: ClippingRectangle {
                        id: wsCard
                        required property int index
                        required property var modelData
                        readonly property int wsId: wsCard.modelData.id
                        readonly property string displayKey: wsCard.modelData.displayKey
                        readonly property bool isActiveWs: !!wsCard.modelData.isActive
                        readonly property bool isSelectedWs: win.selectedWsIdx === wsCard.index
                        readonly property bool isDropTarget: win.dragging && win.dropTargetWsId === wsCard.wsId && win.dragFromWsId !== wsCard.wsId
                        readonly property bool hasMatch: !!wsCard.modelData.hasMatch
                        readonly property var wsWindows: wsCard.modelData.windows || []
                        readonly property bool isEmpty: wsCard.wsWindows.length === 0

                        width: win.cardW
                        height: win.cardH
                        radius: Theme.radiusMd
                        color: Theme.surfaceCard
                        opacity: (win.overviewModel.filtering && !wsCard.hasMatch) ? 0.34 : 1.0
                        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                        Component.onCompleted: win.registerCard(wsCard.wsId, wsCard)
                        Component.onDestruction: win.registerCard(wsCard.wsId, null)

                        // Cached live desktop wallpaper shared across all 10 cards
                        Image {
                            anchors.fill: parent
                            visible: win.wallpaperUrl.length > 0
                            source: win.wallpaperUrl
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                            smooth: true
                            sourceSize: Qt.size(480, 300)
                        }

                        // Tonal vibrancy scrim (active shines bright; inactive calmly dimmed)
                        Rectangle {
                            anchors.fill: parent
                            color: wsCard.isDropTarget
                                ? Theme.alpha(Theme.accent, 0.28)
                                : Theme.alpha(
                                    Theme.glassPanel,
                                    wsCard.isActiveWs
                                        ? (wsCard.isEmpty ? 0.28 : 0.06)
                                        : ((wsCard.isSelectedWs || wsBgMa.containsMouse)
                                            ? (wsCard.isEmpty ? 0.34 : 0.16)
                                            : (wsCard.isEmpty ? 0.52 : 0.36))
                                )
                            Behavior on color { ColorAnimation { duration: 120 } }
                        }

                        // Click empty workspace card area -> switch to workspace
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

                        // Empty workspace watermark (+ Empty) or Drop label
                        Column {
                            anchors.centerIn: parent
                            visible: wsCard.isEmpty || wsCard.isDropTarget
                            z: wsCard.isDropTarget ? 45 : 1
                            spacing: 2

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: wsCard.isDropTarget ? "󰜄" : "+"
                                color: wsCard.isDropTarget
                                    ? Theme.textPrimary
                                    : Theme.alpha(Theme.textPrimary, (wsCard.isActiveWs || wsBgMa.containsMouse) ? 0.78 : 0.48)
                                font.family: wsCard.isDropTarget ? Theme.fontIcon : Theme.fontUI
                                font.pixelSize: wsCard.isDropTarget ? 18 : 16
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: wsCard.isDropTarget ? "Drop to move" : "Empty"
                                color: wsCard.isDropTarget
                                    ? Theme.textPrimary
                                    : Theme.alpha(Theme.textPrimary, (wsCard.isActiveWs || wsBgMa.containsMouse) ? 0.72 : 0.44)
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: wsCard.isDropTarget ? Font.DemiBold : Font.Normal
                            }
                        }

                        // Full-card proportional window previews
                        Item {
                            id: stage
                            anchors.fill: parent
                            anchors.margins: 6
                            z: 5

                            readonly property var laidOut: OverviewLogic.computeMiniLayout(
                                wsCard.wsWindows,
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
                                    readonly property bool isSelected: wsCard.isSelectedWs && win.selectedWinIdx === winTile.index
                                    readonly property bool isHovered: tileMa.containsMouse || closeTileMa.containsMouse
                                    readonly property bool isBeingDragged: win.dragging && win.dragAddr === winTile.wData.address && winTile.wData.address.length > 0
                                    readonly property string iconSrc: win.iconPathForClass(winTile.wData.appClass)

                                    x: winTile.modelData.x
                                    y: winTile.modelData.y
                                    width: winTile.modelData.w
                                    height: winTile.modelData.h
                                    z: (winTile.isSelected || winTile.isHovered) ? 30 : winTile.modelData.zOrder
                                    opacity: winTile.isBeingDragged
                                        ? 0.30
                                        : ((win.overviewModel.filtering && !winTile.wData.matchesFilter) ? 0.25 : 1.0)
                                    scale: (!win.dragging && (winTile.isHovered || winTile.isSelected)) ? 1.02 : 1.0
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
                                                Math.max(120, Math.round(winTile.width * 1.5)),
                                                Math.max(80, Math.round(winTile.height * 1.5))
                                            )
                                        }

                                        // Clean fallback when compositor has no frame yet
                                        Column {
                                            anchors.centerIn: parent
                                            visible: !scView.hasContent
                                            spacing: 3

                                            IconImage {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                width: Math.min(26, Math.max(16, Math.round(winTile.height * 0.34)))
                                                height: width
                                                visible: winTile.iconSrc.length > 0
                                                source: winTile.iconSrc
                                                smooth: true
                                            }

                                            Text {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                visible: winTile.height >= 46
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

                                        // Subtle hover/selected highlight wash
                                        Rectangle {
                                            anchors.fill: parent
                                            color: Theme.alpha(Theme.textPrimary, (winTile.isSelected || winTile.isHovered) ? 0.10 : 0.0)
                                            Behavior on color { ColorAnimation { duration: 90 } }
                                        }

                                        // Hover/selected title strip (hidden at rest so thumbnails stay crisp & clean)
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            height: 18
                                            color: Theme.alpha(Theme.glassPanel, 0.86)
                                            opacity: (!win.dragging && (winTile.isHovered || winTile.isSelected)) ? 1.0 : 0.0
                                            visible: opacity > 0.01 && winTile.height >= 36
                                            Behavior on opacity { NumberAnimation { duration: 90 } }

                                            Row {
                                                anchors.fill: parent
                                                anchors.leftMargin: 5
                                                anchors.rightMargin: 5
                                                spacing: 4

                                                IconImage {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: 11
                                                    height: 11
                                                    visible: winTile.iconSrc.length > 0
                                                    source: winTile.iconSrc
                                                    smooth: true
                                                }

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: Math.max(10, parent.width - (winTile.iconSrc.length > 0 ? 15 : 0))
                                                    text: winTile.wData.title
                                                    color: Theme.textPrimary
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 9
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                }
                                            }
                                        }
                                    }

                                    // Click to focus, middle-click to close, drag to move across workspaces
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

                                    // Hover-revealed close button
                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.margins: 3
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

                        // Borderless top-left workspace key badge (1-9, 0)
                        Rectangle {
                            z: 50
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.topMargin: 6
                            anchors.leftMargin: 6
                            width: 20
                            height: 20
                            radius: Theme.radiusXs
                            color: wsCard.isActiveWs
                                ? Theme.accent
                                : ((wsCard.isSelectedWs || wsBgMa.containsMouse)
                                    ? Theme.alpha(Theme.textPrimary, 0.90)
                                    : Theme.alpha(Theme.glassPanel, 0.78))
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Text {
                                anchors.centerIn: parent
                                text: wsCard.displayKey
                                color: (wsCard.isActiveWs || wsCard.isSelectedWs || wsBgMa.containsMouse)
                                    ? Theme.textOnAccent
                                    : Theme.textPrimary
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.weight: wsCard.isActiveWs ? Font.Bold : Font.DemiBold
                            }
                        }

                        // Sleek borderless active workspace bottom indicator bar
                        Rectangle {
                            z: 50
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 4
                            width: wsCard.isActiveWs ? 36 : (wsCard.isSelectedWs ? 20 : 0)
                            height: 3
                            radius: 1.5
                            color: wsCard.isActiveWs ? Theme.accent : Theme.alpha(Theme.textPrimary, 0.72)
                            opacity: (wsCard.isActiveWs || wsCard.isSelectedWs) ? 1.0 : 0.0
                            Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                            Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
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
            height: 28
            width: Math.min(280, dragGhostRow.implicitWidth + 18)
            radius: Theme.radiusMd
            color: Theme.alpha(Theme.glassPanel, 0.94)

            Row {
                id: dragGhostRow
                anchors.centerIn: parent
                spacing: 6

                IconImage {
                    readonly property string ic: win.iconPathForClass(win.dragAppClass)
                    anchors.verticalCenter: parent.verticalCenter
                    width: 13
                    height: 13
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
    }
}
