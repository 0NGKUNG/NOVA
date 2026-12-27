import QtQuick
import QtQuick.Layouts
import "../../../config"

// Floating right-click process context menu + Priority submenu with hover grace timer
// and proper height clamping.
Item {
    id: ctxLayer

    required property var tm

    readonly property bool isOpen: ctxMenu.visible

    function openForRow(mx, my, rKey, pid, name, winAddr, state, isTray) {
        ctxMenu.openForRow(mx, my, rKey, pid, name, winAddr, state, isTray);
    }

    function close() {
        const wasOpen = ctxMenu.visible;
        ctxMenu.close();
        return wasOpen;
    }

    Timer {
        id: prioCloseTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (!prioHover.hovered && !prioSubHover.hovered) {
                ctxMenu.prioOpen = false;
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        visible: ctxMenu.visible
        z: 90
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: ctxMenu.close()
    }

    Rectangle {
        id: ctxMenu
        visible: false
        z: 100
        width: 214
        height: ctxCol.implicitHeight + 12
        x: Math.max(8, Math.min(ctxLayer.width - width - 8, anchorX))
        y: Math.max(8, Math.min(ctxLayer.height - height - 8, anchorY))
        radius: 12
        color: Theme.surfaceMenu
        transformOrigin: Item.TopLeft

        property real anchorX: 0
        property real anchorY: 0
        property string targetKey: ""
        property int targetPid: 0
        property string targetName: ""
        property string targetWinAddr: ""
        property string targetState: ""
        property bool targetIsTray: false
        property bool prioOpen: false
        property string confirmAction: "" // "" | "term" | "kill"

        opacity: visible ? 1.0 : 0.0
        scale: visible ? 1.0 : 0.96
        Behavior on opacity { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

        function openForRow(mx, my, rKey, pid, name, winAddr, state, isTray) {
            prioCloseTimer.stop();
            targetKey = rKey;
            targetPid = pid || 0;
            targetName = name || (isTray ? "Tray App" : ("PID " + pid));
            targetWinAddr = winAddr || "";
            targetState = state || "";
            targetIsTray = !!isTray;
            prioOpen = false;
            confirmAction = "";
            anchorX = mx + 6;
            anchorY = my + 6;
            visible = true;
        }

        function close() {
            prioCloseTimer.stop();
            visible = false;
            prioOpen = false;
            confirmAction = "";
        }

        ColumnLayout {
            id: ctxCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 6
            spacing: 2

            // Header: Process name + PID / Tray pill
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 6
                Layout.rightMargin: 4
                Layout.topMargin: 2
                Layout.bottomMargin: 4
                spacing: 6

                Text {
                    Layout.fillWidth: true
                    text: ctxMenu.targetName
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Rectangle {
                    implicitWidth: pidChipTxt.implicitWidth + 10
                    implicitHeight: 17
                    radius: 5
                    color: ctxMenu.targetIsTray ? Theme.warnTint : Theme.surfaceBorderSubtle
                    Text {
                        id: pidChipTxt
                        anchors.centerIn: parent
                        text: ctxMenu.targetIsTray
                            ? (ctxMenu.targetPid > 0 ? ("Tray · " + ctxMenu.targetPid) : "Tray")
                            : String(ctxMenu.targetPid)
                        color: ctxMenu.targetIsTray ? Theme.yellow : Theme.textSubtext0
                        font.family: Theme.fontIcon
                        font.pixelSize: 9
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; Layout.bottomMargin: 2; height: 1; color: Theme.surfaceBorderSubtle }

            // Open tray app
            Rectangle {
                visible: ctxMenu.targetIsTray
                Layout.fillWidth: true
                height: 28
                radius: 7
                color: trayCtxMouse.containsMouse ? Theme.alpha(Theme.yellow, 0.16) : "transparent"
                Behavior on color { ColorAnimation { duration: 90 } }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { Layout.preferredWidth: 16; horizontalAlignment: Text.AlignHCenter; text: "󰖲"; color: Theme.yellow; font.family: Theme.fontIcon; font.pixelSize: 12 }
                    Text { text: "Open tray app"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                    Item { Layout.fillWidth: true }
                }
                MouseArea {
                    id: trayCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onEntered: prioCloseTimer.restart()
                    onClicked: { ctxLayer.tm.activateTrayRow(ctxMenu.targetKey); ctxMenu.close(); }
                }
            }

            // Focus window
            Rectangle {
                visible: !ctxMenu.targetIsTray && ctxMenu.targetWinAddr.length > 0
                Layout.fillWidth: true
                height: 28
                radius: 7
                color: focusCtxMouse.containsMouse ? Theme.accentTint : "transparent"
                Behavior on color { ColorAnimation { duration: 90 } }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { Layout.preferredWidth: 16; horizontalAlignment: Text.AlignHCenter; text: "󰖲"; color: Theme.accent; font.family: Theme.fontIcon; font.pixelSize: 12 }
                    Text { text: "Focus window"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                    Item { Layout.fillWidth: true }
                }
                MouseArea {
                    id: focusCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onEntered: prioCloseTimer.restart()
                    onClicked: { ctxLayer.tm.focusSelectedWindow(ctxMenu.targetKey); ctxMenu.close(); }
                }
            }

            // Suspend / Resume
            Rectangle {
                visible: ctxMenu.targetPid > 0
                Layout.fillWidth: true
                height: 28
                radius: 7
                color: suspCtxMouse.containsMouse ? Theme.warnTint : "transparent"
                Behavior on color { ColorAnimation { duration: 90 } }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { Layout.preferredWidth: 16; horizontalAlignment: Text.AlignHCenter; text: ctxMenu.targetState === "T" ? "󰐊" : "󰏤"; color: Theme.yellow; font.family: Theme.fontIcon; font.pixelSize: 12 }
                    Text { text: ctxMenu.targetState === "T" ? "Resume process" : "Suspend process"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                    Item { Layout.fillWidth: true }
                }
                MouseArea {
                    id: suspCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onEntered: prioCloseTimer.restart()
                    onClicked: { ctxLayer.tm.toggleSuspendPid(ctxMenu.targetPid, ctxMenu.targetState === "T"); ctxMenu.close(); }
                }
            }

            // Efficiency mode
            Rectangle {
                visible: ctxMenu.targetPid > 0
                Layout.fillWidth: true
                height: 28
                radius: 7
                color: effCtxMouse.containsMouse ? Theme.successTint : "transparent"
                Behavior on color { ColorAnimation { duration: 90 } }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { Layout.preferredWidth: 16; horizontalAlignment: Text.AlignHCenter; text: "󰌪"; color: Theme.green; font.family: Theme.fontIcon; font.pixelSize: 12 }
                    Text { text: "Efficiency mode"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        implicitWidth: idleTag.implicitWidth + 8
                        implicitHeight: 16
                        radius: 4
                        color: Theme.alpha(Theme.green, 0.10)
                        Text { id: idleTag; anchors.centerIn: parent; text: "IDLE"; color: Theme.green; font.family: Theme.fontIcon; font.pixelSize: 8; font.weight: Font.Bold }
                    }
                }
                MouseArea {
                    id: effCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onEntered: prioCloseTimer.restart()
                    onClicked: { ctxLayer.tm.setEfficiencyMode(ctxMenu.targetPid); ctxMenu.close(); }
                }
            }

            // Priority submenu trigger (with HoverHandler + grace timer)
            Rectangle {
                id: prioTrigger
                visible: ctxMenu.targetPid > 0
                Layout.fillWidth: true
                height: 28
                radius: 7
                color: (prioHover.hovered || ctxMenu.prioOpen) ? Theme.mauveTint : "transparent"
                Behavior on color { ColorAnimation { duration: 90 } }

                HoverHandler {
                    id: prioHover
                    onHoveredChanged: {
                        if (hovered) {
                            prioCloseTimer.stop();
                            ctxMenu.prioOpen = true;
                        } else {
                            prioCloseTimer.restart();
                        }
                    }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { Layout.preferredWidth: 16; horizontalAlignment: Text.AlignHCenter; text: "󰓅"; color: Theme.mauve; font.family: Theme.fontIcon; font.pixelSize: 12 }
                    Text { text: "Priority"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                    Item { Layout.fillWidth: true }
                    Text { text: "›"; color: ctxMenu.prioOpen ? Theme.mauve : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 13; font.weight: Font.Bold }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        prioCloseTimer.stop();
                        ctxMenu.prioOpen = !ctxMenu.prioOpen;
                    }
                }
            }

            Rectangle {
                visible: ctxMenu.targetPid > 0
                Layout.fillWidth: true
                Layout.topMargin: 2
                Layout.bottomMargin: 2
                height: 1
                color: Theme.surfaceBorderSubtle
            }

            // End task (SIGTERM — 2-click confirm)
            Rectangle {
                visible: ctxMenu.targetPid > 1
                Layout.fillWidth: true
                height: 28
                radius: 7
                color: (endCtxMouse.containsMouse || ctxMenu.confirmAction === "term") ? Theme.dangerTint : "transparent"
                Behavior on color { ColorAnimation { duration: 90 } }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { Layout.preferredWidth: 16; horizontalAlignment: Text.AlignHCenter; text: "󰅖"; color: Theme.red; font.family: Theme.fontIcon; font.pixelSize: 12 }
                    Text { text: ctxMenu.confirmAction === "term" ? "Click again to end task" : "End task"; color: (endCtxMouse.containsMouse || ctxMenu.confirmAction === "term") ? Theme.red : Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        implicitWidth: termTag.implicitWidth + 8
                        implicitHeight: 16
                        radius: 4
                        color: (endCtxMouse.containsMouse || ctxMenu.confirmAction === "term") ? Theme.dangerTint : Theme.alpha(Theme.textWhite, 0.07)
                        Text { id: termTag; anchors.centerIn: parent; text: ctxMenu.confirmAction === "term" ? "CONFIRM" : "TERM"; color: (endCtxMouse.containsMouse || ctxMenu.confirmAction === "term") ? Theme.red : Theme.textMuted; font.family: Theme.fontIcon; font.pixelSize: 8 }
                    }
                }
                MouseArea {
                    id: endCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onEntered: prioCloseTimer.restart()
                    onClicked: {
                        if (ctxMenu.confirmAction !== "term") {
                            ctxMenu.confirmAction = "term";
                            return;
                        }
                        ctxLayer.tm.endTaskImmediate(ctxMenu.targetPid, "TERM");
                        ctxMenu.close();
                    }
                }
            }

            // End process tree (SIGKILL — 2-click confirm)
            Rectangle {
                visible: ctxMenu.targetPid > 1
                Layout.fillWidth: true
                height: 28
                radius: 7
                color: (treeCtxMouse.containsMouse || ctxMenu.confirmAction === "kill") ? Theme.alpha(Theme.red, 0.20) : "transparent"
                Behavior on color { ColorAnimation { duration: 90 } }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { Layout.preferredWidth: 16; horizontalAlignment: Text.AlignHCenter; text: "󰚃"; color: Theme.red; font.family: Theme.fontIcon; font.pixelSize: 12 }
                    Text { text: ctxMenu.confirmAction === "kill" ? "Click again to force kill" : "End process tree"; color: (treeCtxMouse.containsMouse || ctxMenu.confirmAction === "kill") ? Theme.red : Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        implicitWidth: killTag.implicitWidth + 8
                        implicitHeight: 16
                        radius: 4
                        color: (treeCtxMouse.containsMouse || ctxMenu.confirmAction === "kill") ? Theme.alpha(Theme.red, 0.20) : Theme.alpha(Theme.textWhite, 0.07)
                        Text { id: killTag; anchors.centerIn: parent; text: ctxMenu.confirmAction === "kill" ? "CONFIRM" : "KILL"; color: (treeCtxMouse.containsMouse || ctxMenu.confirmAction === "kill") ? Theme.red : Theme.textMuted; font.family: Theme.fontIcon; font.pixelSize: 8 }
                    }
                }
                MouseArea {
                    id: treeCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onEntered: prioCloseTimer.restart()
                    onClicked: {
                        if (ctxMenu.confirmAction !== "kill") {
                            ctxMenu.confirmAction = "kill";
                            return;
                        }
                        const pids = ctxLayer.tm.appTreePids[ctxMenu.targetKey];
                        if (Array.isArray(pids) && pids.length > 0) ctxLayer.tm.endTreeImmediate(pids);
                        else ctxLayer.tm.endTaskImmediate(ctxMenu.targetPid, "KILL");
                        ctxMenu.close();
                    }
                }
            }
        }
    }

    // Priority Submenu (clamped with prioSubMenu.height and kept alive via HoverHandler + grace timer)
    Rectangle {
        id: prioSubMenu
        visible: ctxMenu.visible && ctxMenu.prioOpen && ctxMenu.targetPid > 0
        z: 101
        width: 170
        height: prioCol.implicitHeight + 12
        radius: 12
        color: Theme.surfaceMenu

        x: (ctxMenu.x + ctxMenu.width + 6 + width <= ctxLayer.width - 8)
            ? (ctxMenu.x + ctxMenu.width + 6)
            : Math.max(8, ctxMenu.x - width - 6)
        y: Math.max(8, Math.min(ctxLayer.height - height - 8, ctxMenu.y + prioTrigger.y))

        HoverHandler {
            id: prioSubHover
            onHoveredChanged: {
                if (hovered) prioCloseTimer.stop();
                else prioCloseTimer.restart();
            }
        }

        ColumnLayout {
            id: prioCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 6
            spacing: 2

            Repeater {
                model: [
                    { label: "High",         nice: "-10", val: -10, dot: Theme.red },
                    { label: "Above normal", nice: "-5",  val: -5,  dot: Theme.peach },
                    { label: "Normal",       nice: "0",   val: 0,   dot: Theme.accent },
                    { label: "Below normal", nice: "+5",  val: 5,   dot: Theme.teal },
                    { label: "Low",          nice: "+15", val: 15,  dot: Theme.textSubtext0 }
                ]

                delegate: Rectangle {
                    required property var modelData
                    Layout.fillWidth: true
                    height: 26
                    radius: 7
                    color: pItemMouse.containsMouse ? Theme.mauveTint : "transparent"
                    Behavior on color { ColorAnimation { duration: 90 } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        Rectangle { width: 6; height: 6; radius: 3; color: modelData.dot }
                        Text { text: modelData.label; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            implicitWidth: niceBadge.implicitWidth + 8
                            implicitHeight: 16
                            radius: 4
                            color: Theme.surfaceCard
                            Text { id: niceBadge; anchors.centerIn: parent; text: modelData.nice; color: Theme.textSubtext0; font.family: Theme.fontIcon; font.pixelSize: 8 }
                        }
                    }

                    MouseArea {
                        id: pItemMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ctxLayer.tm.setProcessNice(ctxMenu.targetPid, modelData.val);
                            ctxMenu.close();
                        }
                    }
                }
            }
        }
    }
}
