import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"
import "../../utils/CalendarLogic.js" as CalLogic

// Focus Pomodoro Timer & Quick Today Schedule / Tasks (backed by FocusService & CalendarService)
Item {
    id: root

    readonly property int preferredWidth: 620
    readonly property var todayTasks: {
        const today = CalendarService.todayDateString();
        const occ = CalLogic.occurrencesForDate(CalendarService.calendarItems, today, today);
        return occ.schedule.concat(occ.todos);
    }
    readonly property int taskCount: root.todayTasks.length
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
        CalendarService.addCalendarItem(title, startTime, "Personal");
        taskInput.text = "";
    }

    function focusContent(ch) {
        if (ch && ch.length > 0) taskInput.text += ch;
        taskInput.cursorPosition = taskInput.text.length;
        taskInput.forceActiveFocus();
    }

    function stepSubTab(delta) {
        const order = ["focus", "short", "long"];
        let idx = order.indexOf(FocusService.focusMode);
        if (idx < 0) idx = 0;
        const nextIdx = (idx + delta + order.length) % order.length;
        FocusService.setFocusMode(order[nextIdx]);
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
            if (IslandState.activeTab === "focus") focusTimer.restart();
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

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Row {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: Theme.spaceSm

                    Repeater {
                        model: [
                            { id: "focus", label: "Focus 25m" },
                            { id: "short", label: "Short 5m" },
                            { id: "long",  label: "Long 15m" }
                        ]

                        delegate: Rectangle {
                            id: modePill
                            required property var modelData
                            readonly property bool active: FocusService.focusMode === modelData.id
                            readonly property bool navFocused: modePill.active && IslandState.navZone === "sub"

                            implicitWidth: modeTxt.implicitWidth + 14
                            implicitHeight: 26
                            radius: 7
                            color: modePill.navFocused
                                ? Theme.alpha(Theme.textPrimary, 0.18)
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
                                onClicked: FocusService.setFocusMode(modePill.modelData.id)
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: FocusService.focusRunning ? "Running" : "Paused"
                    color: FocusService.focusRunning ? Theme.green : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: FocusService.focusTimeText
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 24
                    font.weight: Font.DemiBold
                }

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: toggleTxt.implicitWidth + 18
                    implicitHeight: 28
                    radius: Theme.radiusMd
                    color: toggleMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill

                    Text {
                        id: toggleTxt
                        anchors.centerIn: parent
                        text: FocusService.focusRunning ? "Pause" : "Start"
                        color: FocusService.focusRunning ? Theme.yellow : Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: toggleMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: FocusService.toggleFocus()
                    }
                }

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: resetTxt.implicitWidth + 14
                    implicitHeight: 28
                    radius: Theme.radiusMd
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
                        onClicked: FocusService.resetFocus()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 4
                radius: 2
                color: Theme.alpha(Theme.textPrimary, 0.11)

                Rectangle {
                    width: parent.width * FocusService.focusProgress
                    height: parent.height
                    radius: 2
                    color: FocusService.focusRunning ? Theme.green : Theme.accent
                    Behavior on width { NumberAnimation { duration: 250 } }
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
        radius: Theme.radiusLg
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
                    selectionColor: Theme.selectionBg
                    selectedTextColor: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    clip: true

                    onActiveFocusChanged: { if (activeFocus) IslandState.navZone = "content"; }

                    Keys.onEscapePressed: event => {
                        event.accepted = true;
                        if (taskInput.text.length > 0) taskInput.text = "";
                    }
                    Keys.onUpPressed: event => {
                        event.accepted = true;
                        IslandState.navZone = "sub";
                    }
                    Keys.onLeftPressed: event => {
                        if (taskInput.text.length === 0) { event.accepted = true; IslandState.stepMainTab(-1); }
                        else event.accepted = false;
                    }
                    Keys.onRightPressed: event => {
                        if (taskInput.text.length === 0) { event.accepted = true; IslandState.stepMainTab(1); }
                        else event.accepted = false;
                    }
                    Keys.onReturnPressed: event => { event.accepted = true; root.addTaskFromInput(); }
                    Keys.onEnterPressed: event => { event.accepted = true; root.addTaskFromInput(); }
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

    // 3. Scrollable Tasks List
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
            model: root.todayTasks

            delegate: Rectangle {
                id: taskRow
                required property var modelData
                readonly property bool isDone: !!modelData.done

                width: tasksList.width
                height: 38
                radius: 9
                color: rowMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard

                MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CalendarService.toggleCalendarDoneKey(taskRow.modelData.item.id, taskRow.modelData.doneKey)
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        width: 16
                        height: 16
                        radius: 8
                        color: taskRow.isDone ? Theme.green : Theme.alpha(Theme.textPrimary, 0.14)

                        Text {
                            anchors.centerIn: parent
                            visible: taskRow.isDone
                            text: "✓"
                            color: Theme.textOnAccent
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
                        text: (taskRow.modelData.item && taskRow.modelData.item.title) ? taskRow.modelData.item.title : ""
                        color: taskRow.isDone ? Theme.textMuted : Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.strikeout: taskRow.isDone
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        visible: !taskRow.modelData.isRep
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 22
                        implicitHeight: 22
                        radius: Theme.radiusSm
                        color: delMouse.containsMouse ? Theme.alpha(Theme.red, 0.21) : "transparent"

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
                            onClicked: CalendarService.deleteCalendarItem(taskRow.modelData.item.id)
                        }
                    }
                }
            }
        }

        Text {
            anchors.centerIn: parent
            visible: root.todayTasks.length === 0
            text: "No tasks or classes for today"
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 12
        }
    }
}
