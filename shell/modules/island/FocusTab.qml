import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Focus Pomodoro Timer & Quick Today Schedule / Tasks (synced with nova-daemon /api/calendar)
Item {
    id: root

    readonly property int preferredWidth: 620
    readonly property int taskCount: NovaDaemon.calendarItems ? NovaDaemon.calendarItems.length : 0
    readonly property int tasksAreaHeight: taskCount === 0 ? 34 : Math.min(248, taskCount * 43 - 5)
    readonly property int preferredHeight: 8 + 76 + 8 + 36 + 8 + tasksAreaHeight + 12

    function addTaskFromInput() {
        const raw = taskInput.text.trim();
        if (!raw) return;
        let startTime = "";
        let title = raw;
        const m = raw.match(/^(\d{1,2}:\d{2})\s+(.+)$/);
        if (m) {
            startTime = m[1];
            title = m[2].trim();
        }
        NovaDaemon.addCalendarItem(title, startTime, "Personal");
        taskInput.text = "";
    }

    function focusContent(ch) {
        if (ch && ch.length > 0) {
            taskInput.text += ch;
        }
        taskInput.cursorPosition = taskInput.text.length;
        taskInput.forceActiveFocus();
    }

    function stepSubTab(delta) {
        const order = ["focus", "short", "long"];
        let idx = order.indexOf(NovaDaemon.focusMode);
        if (idx < 0) idx = 0;
        const nextIdx = (idx + delta + order.length) % order.length;
        NovaDaemon.setFocusMode(order[nextIdx]);
    }

    Timer {
        id: focusTimer
        interval: 20
        onTriggered: {
            if (IslandState.open && IslandState.activeTab === "focus" && IslandState.navZone === "content") {
                taskInput.forceActiveFocus();
            }
        }
    }

    Component.onCompleted: focusTimer.restart()

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            focusTimer.restart();
        }
    }

    // 1. Sleek Horizontal Pomodoro Card (76px tall)
    Rectangle {
        id: pomoCard
        anchors.top: parent.top
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.rightMargin: 14
        height: 76
        radius: 12
        color: Theme.surfaceCard

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            anchors.topMargin: 10
            anchors.bottomMargin: 10
            spacing: 8

            // Single horizontal controls row: Mode pills | spacer | Countdown + Status | Start/Pause | Reset
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Row {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 6

                    Repeater {
                        model: [
                            { id: "focus", label: "Focus 25m" },
                            { id: "short", label: "Short 5m" },
                            { id: "long",  label: "Long 15m" }
                        ]

                        delegate: Rectangle {
                            id: modePill
                            required property var modelData
                            readonly property bool active: NovaDaemon.focusMode === modelData.id
                            readonly property bool navFocused: modePill.active && IslandState.navZone === "sub"

                            implicitWidth: modeTxt.implicitWidth + 14
                            implicitHeight: 26
                            radius: 7
                            color: modePill.navFocused
                                ? "#2effffff"
                                : (modePill.active ? Theme.islandPill : (mMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                            Rectangle {
                                visible: modePill.navFocused
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 2
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 14
                                height: 2
                                radius: 1
                                color: Theme.accent
                            }

                            Text {
                                id: modeTxt
                                anchors.centerIn: parent
                                text: modePill.modelData.label
                                color: modePill.active ? Theme.textPrimary : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: modePill.active ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                id: mMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: NovaDaemon.setFocusMode(modePill.modelData.id)
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: NovaDaemon.focusRunning ? "Running" : "Paused"
                    color: NovaDaemon.focusRunning ? Theme.green : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: NovaDaemon.focusTimeText
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 24
                    font.weight: Font.DemiBold
                }

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: toggleTxt.implicitWidth + 18
                    implicitHeight: 28
                    radius: 8
                    color: toggleMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill

                    Text {
                        id: toggleTxt
                        anchors.centerIn: parent
                        text: NovaDaemon.focusRunning ? "Pause" : "Start"
                        color: NovaDaemon.focusRunning ? Theme.yellow : Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: toggleMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NovaDaemon.toggleFocus()
                    }
                }

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: resetTxt.implicitWidth + 14
                    implicitHeight: 28
                    radius: 8
                    color: resetMouse.containsMouse ? Theme.islandPillHover : "transparent"

                    Text {
                        id: resetTxt
                        anchors.centerIn: parent
                        text: "Reset"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: resetMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NovaDaemon.resetFocus()
                    }
                }
            }

            // Thin borderless progress track pinned along card bottom
            Rectangle {
                Layout.fillWidth: true
                height: 4
                radius: 2
                color: "#1cffffff"

                Rectangle {
                    width: parent.width * NovaDaemon.focusProgress
                    height: parent.height
                    radius: 2
                    color: NovaDaemon.focusRunning ? Theme.green : Theme.accent

                    Behavior on width {
                        NumberAnimation { duration: 250 }
                    }
                }
            }
        }
    }

    // 2. Quick-Add Task / Schedule Row
    Rectangle {
        id: addBox
        anchors.top: pomoCard.bottom
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.rightMargin: 14
        height: 36
        radius: 10
        color: Theme.surfaceCard

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 8
            spacing: 8

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                TextInput {
                    id: taskInput
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    color: Theme.textPrimary
                    selectionColor: "#5589b4fa"
                    selectedTextColor: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    clip: true

                    onActiveFocusChanged: {
                        if (activeFocus) IslandState.navZone = "content";
                    }

                    Keys.onEscapePressed: event => {
                        event.accepted = true;
                        if (taskInput.text.length > 0) taskInput.text = "";
                    }
                    Keys.onUpPressed: event => {
                        event.accepted = true;
                        IslandState.navZone = "sub";
                    }
                    Keys.onLeftPressed: event => {
                        if (taskInput.text.length === 0) {
                            event.accepted = true;
                            IslandState.stepMainTab(-1);
                        } else {
                            event.accepted = false;
                        }
                    }
                    Keys.onRightPressed: event => {
                        if (taskInput.text.length === 0) {
                            event.accepted = true;
                            IslandState.stepMainTab(1);
                        } else {
                            event.accepted = false;
                        }
                    }
                    Keys.onReturnPressed: event => {
                        event.accepted = true;
                        root.addTaskFromInput();
                    }
                    Keys.onEnterPressed: event => {
                        event.accepted = true;
                        root.addTaskFromInput();
                    }
                    Keys.onPressed: event => {
                        if (event.modifiers & Qt.AltModifier) {
                            if (event.key === Qt.Key_1) { event.accepted = true; IslandState.switchTab("search"); }
                            else if (event.key === Qt.Key_2) { event.accepted = true; IslandState.switchTab("agents"); }
                            else if (event.key === Qt.Key_3) { event.accepted = true; IslandState.switchTab("chat"); }
                            else if (event.key === Qt.Key_4) { event.accepted = true; IslandState.switchTab("system"); }
                            else if (event.key === Qt.Key_5) { event.accepted = true; IslandState.switchTab("apps"); }
                            else if (event.key === Qt.Key_6) { event.accepted = true; IslandState.switchTab("focus"); }
                            else if (event.key === Qt.Key_7) { event.accepted = true; IslandState.switchTab("clip"); }
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    visible: taskInput.text.length === 0
                    text: "Add task or lecture… (e.g. 14:00 OS Lab)"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 24
                implicitHeight: 24
                radius: 7
                color: addMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill

                Text {
                    anchors.centerIn: parent
                    text: "+"
                    color: Theme.accent
                    font.family: Theme.fontUI
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: addMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.addTaskFromInput()
                }
            }
        }
    }

    // 3. Scrollable Tasks List (expands cleanly with task count up to 248px)
    Item {
        anchors.top: addBox.bottom
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.rightMargin: 14
        height: root.tasksAreaHeight
        clip: true

        ListView {
            id: tasksList
            anchors.fill: parent
            spacing: 5
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: NovaDaemon.calendarItems

            delegate: Rectangle {
                id: taskRow
                required property var modelData
                readonly property string todayStr: NovaDaemon.todayDateString()
                readonly property bool isDone: !!(modelData.doneDates && modelData.doneDates[todayStr])

                width: tasksList.width
                height: 38
                radius: 9
                color: rowMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard

                MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: NovaDaemon.toggleCalendarDone(taskRow.modelData.id)
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    // Check circle
                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        width: 16
                        height: 16
                        radius: 8
                        color: taskRow.isDone ? Theme.green : "#24ffffff"

                        Text {
                            anchors.centerIn: parent
                            visible: taskRow.isDone
                            text: "✓"
                            color: "#11111b"
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Bold
                        }
                    }

                    Rectangle {
                        visible: !!(taskRow.modelData.start && taskRow.modelData.start.length > 0)
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: timeChipTxt.implicitWidth + 10
                        implicitHeight: 20
                        radius: 5
                        color: Theme.islandPill

                        Text {
                            id: timeChipTxt
                            anchors.centerIn: parent
                            text: taskRow.modelData.start || ""
                            color: Theme.cyan
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        text: taskRow.modelData.title || ""
                        color: taskRow.isDone ? Theme.textMuted : Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.strikeout: taskRow.isDone
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 22
                        implicitHeight: 22
                        radius: 6
                        color: delMouse.containsMouse ? "#35f38ba8" : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: delMouse.containsMouse ? Theme.red : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                        }

                        MouseArea {
                            id: delMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: NovaDaemon.deleteCalendarItem(taskRow.modelData.id)
                        }
                    }
                }
            }
        }

        Text {
            anchors.centerIn: parent
            visible: NovaDaemon.calendarItems.length === 0
            text: "No tasks or schedule items yet"
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 12
        }
    }
}
