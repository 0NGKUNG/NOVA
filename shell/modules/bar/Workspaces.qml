import QtQuick
import Quickshell.Hyprland
import "../../config"

// Minimal Apple / Celestia-style bars & dots workspace indicator (constant width, zero slide)
Item {
    id: root

    property bool compact: false
    property real targetWidth: 0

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

    function focusWorkspace(target) {
        if (Hyprland.usingLua) {
            const arg = (typeof target === "number") ? target : ("\"" + target + "\"");
            Hyprland.dispatch("hl.dsp.focus({ workspace = " + arg + " })");
        } else {
            Hyprland.dispatch("workspace " + target);
        }
    }

    function wsNumericId(ws) {
        if (!ws) return 0;
        if (ws.id > 0) return ws.id;
        const parsed = parseInt(String(ws.name || ""), 10);
        return (!isNaN(parsed) && parsed > 0) ? parsed : 0;
    }

    // Build sorted list of workspace IDs: always 1..persistentWorkspaces + any occupied higher ones
    readonly property var workspaceIds: {
        const set = {};
        for (let i = 1; i <= Config.persistentWorkspaces; i++) set[i] = true;
        const list = Hyprland.workspaces.values;
        for (let i = 0; i < list.length; i++) {
            const id = root.wsNumericId(list[i]);
            if (id > 0) set[id] = true;
        }
        return Object.keys(set).map(Number).sort((a, b) => a - b);
    }

    function workspaceObj(id) {
        const list = Hyprland.workspaces.values;
        for (let i = 0; i < list.length; i++) {
            if (root.wsNumericId(list[i]) === id) return list[i];
        }
        return null;
    }

    readonly property int focusedId: {
        const fid = root.wsNumericId(Hyprland.focusedWorkspace);
        if (fid > 0) return fid;
        const list = Hyprland.workspaces.values;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].focused) {
                const wid = root.wsNumericId(list[i]);
                if (wid > 0) return wid;
            }
        }
        return 1;
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        onWheel: wheel => {
            if (wheel.angleDelta.y > 0) root.focusWorkspace("e-1");
            else if (wheel.angleDelta.y < 0) root.focusWorkspace("e+1");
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

                readonly property var ws: root.workspaceObj(slot.modelData)
                readonly property bool isActive: root.focusedId === slot.modelData
                readonly property bool isUrgent: !!(ws && ws.urgent)
                readonly property bool isOccupied: ws !== null

                width: root.slotW
                height: root.slotH

                // Subtle hover / urgent tint only (no heavy box behind active bar)
                Rectangle {
                    anchors.fill: parent
                    radius: root.slotH / 2
                    color: {
                        if (slot.isUrgent && !slot.isActive) return "#38f38ba8";
                        if (slotMouse.containsMouse) return Theme.glassPillHover;
                        return "transparent";
                    }

                    Behavior on color {
                        ColorAnimation { duration: 150 }
                    }
                }

                // Centered minimal bar (active) / dot (occupied or empty) — strictly even heights for exact centerline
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

                    Behavior on width {
                        NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                    }
                    Behavior on height {
                        NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                    }
                    Behavior on color {
                        ColorAnimation { duration: 150 }
                    }
                    Behavior on opacity {
                        NumberAnimation { duration: 150 }
                    }
                }

                MouseArea {
                    id: slotMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.focusWorkspace(slot.modelData)
                }
            }
        }
    }
}
