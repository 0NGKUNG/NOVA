import QtQuick
import Quickshell.Hyprland
import "../../config"
import "../../services"

// Minimal Apple / Celestia-style bars & dots workspace indicator (per-monitor, O(1) lookup).
Item {
    id: root

    property bool compact: false
    property real targetWidth: 0
    property int minSlots: Config.persistentWorkspaces
    property var monitor: null

    readonly property int slotW: compact ? 14 : 16
    readonly property int slotH: compact ? 14 : 16
    readonly property int slotSpacing: compact ? 2 : 3
    readonly property int wsCount: root.workspaceIds.length
    readonly property real naturalWidth: wsCount > 0
        ? (wsCount * root.slotW + Math.max(0, wsCount - 1) * root.slotSpacing)
        : 0
    readonly property real effectiveSpacing: (root.targetWidth > naturalWidth && wsCount > 1)
        ? ((root.targetWidth - wsCount * root.slotW) / (wsCount - 1))
        : root.slotSpacing

    implicitWidth: Math.max(naturalWidth, root.targetWidth)
    implicitHeight: root.slotH

    function wsNumericId(ws) {
        if (!ws) return 0;
        if (ws.id > 0) return ws.id;
        const parsed = parseInt(String(ws.name || ""), 10);
        return (!isNaN(parsed) && parsed > 0) ? parsed : 0;
    }

    // Single O(N) map for O(1) delegate lookup
    readonly property var workspaceMap: {
        const map = ({});
        const list = Hyprland.workspaces.values;
        for (let i = 0; i < list.length; i++) {
            const ws = list[i];
            const id = root.wsNumericId(ws);
            if (id > 0) map[id] = ws;
        }
        return map;
    }

    readonly property var workspaceIds: {
        const set = ({});
        for (let i = 1; i <= root.minSlots; i++) set[i] = true;
        const keys = Object.keys(root.workspaceMap);
        for (let i = 0; i < keys.length; i++) set[keys[i]] = true;
        return Object.keys(set).map(Number).sort((a, b) => a - b);
    }

    readonly property int focusedId: {
        if (root.monitor && root.monitor.activeWorkspace) {
            const mid = root.wsNumericId(root.monitor.activeWorkspace);
            if (mid > 0) return mid;
        }
        const fid = root.wsNumericId(Hyprland.focusedWorkspace);
        if (fid > 0) return fid;
        const keys = Object.keys(root.workspaceMap);
        for (let i = 0; i < keys.length; i++) {
            const ws = root.workspaceMap[keys[i]];
            if (ws && ws.focused) return Number(keys[i]);
        }
        return 1;
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        onWheel: wheel => {
            if (wheel.angleDelta.y > 0) HyprlandService.dispatchWorkspaceStep("e-1");
            else if (wheel.angleDelta.y < 0) HyprlandService.dispatchWorkspaceStep("e+1");
        }
    }

    Row {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        spacing: root.effectiveSpacing

        Repeater {
            model: root.workspaceIds

            delegate: Item {
                id: slot
                required property int modelData

                readonly property var ws: root.workspaceMap[slot.modelData] || null
                readonly property bool isActive: root.focusedId === slot.modelData
                readonly property bool isUrgent: !!(ws && ws.urgent)
                readonly property bool isOccupied: ws !== null

                width: root.slotW
                height: root.slotH

                Rectangle {
                    anchors.fill: parent
                    radius: root.slotH / 2
                    color: {
                        if (slot.isUrgent && !slot.isActive) return Theme.alpha(Theme.red, 0.22);
                        if (slotMouse.containsMouse) return Theme.glassPillHover;
                        return "transparent";
                    }
                    Behavior on color { ColorAnimation { duration: 150 } }
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: slot.isActive
                        ? (root.compact ? 10 : 12)
                        : (slot.isOccupied ? (root.compact ? 4 : 6) : 4)
                    height: slot.isActive
                        ? (root.compact ? 4 : 6)
                        : (slot.isOccupied ? (root.compact ? 4 : 6) : 4)
                    radius: height / 2
                    color: {
                        if (slot.isUrgent) return Theme.red;
                        if (slot.isActive) return Theme.textPrimary;
                        if (slot.isOccupied) return Theme.textSecondary;
                        return slotMouse.containsMouse ? Theme.textMuted : Theme.textDim;
                    }
                    opacity: slot.isActive ? 1.0 : (slot.isOccupied ? (slotMouse.containsMouse ? 1.0 : 0.85) : 1.0)

                    Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                    Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: 150 } }
                    Behavior on opacity { NumberAnimation { duration: 150 } }
                }

                MouseArea {
                    id: slotMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: HyprlandService.dispatchWorkspace(slot.modelData)
                }
            }
        }
    }
}
