import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "../../../utils/CalendarLogic.js" as CalLogic

// Column 1 (316px): Today/Week Timeline <-> Full Month Grid <-> Lazy Repeat/Special Manager.
Rectangle {
    id: card

    property bool externalInputFocused: false

    property string viewMode: "today" // "today" | "month" | "repeat"
    property bool _hoverFocused: false
    property bool _modeTransitioning: false
    property int calYear: new Date().getFullYear()
    property int calMonth: new Date().getMonth()
    property string todayKey: CalLogic.todayKey()
    property string selectedDateKey: CalLogic.todayKey()
    property string editingItemId: ""
    property var editingItemObj: null
    property string expandedFlagTime: ""
    property color pickedColor: Theme.accent
    property bool colorPickerOpen: false
    property string inputError: ""
    property int nowMinutes: (new Date().getHours() * 60 + new Date().getMinutes())
    property bool _pendingRepeatOpen: false
    property var _pendingRepeatObj: null

    readonly property var monthCells: CalLogic.buildMonthCells(calYear, calMonth)
    readonly property var monthRows: CalLogic.buildMonthRows(monthCells)
    readonly property int selectedWeekIndex: CalLogic.findWeekIndex(monthRows, selectedDateKey)
    readonly property var dayData: CalLogic.occurrencesForDate(CalendarService.calendarItems, selectedDateKey, todayKey)
    readonly property var selectedHoliday: HolidayService.getHoliday(selectedDateKey)
    readonly property var selectedSpecials: CalLogic.specialsForDate(CalendarService.calendarItems, selectedDateKey, String(Theme.mauve))
    readonly property bool showingOtherMonth: {
        const now = new Date();
        return calYear !== now.getFullYear() || calMonth !== now.getMonth();
    }
    readonly property bool showingOtherDate: viewMode === "today" ? (selectedDateKey !== todayKey) : showingOtherMonth
    readonly property string headerMonthYear: {
        if (viewMode === "today") {
            const dt = CalLogic.parseDateKey(selectedDateKey);
            return CalLogic.FULL_MONTHS[dt.getMonth()] + " " + dt.getFullYear();
        }
        return CalLogic.FULL_MONTHS[calMonth] + " " + calYear;
    }
    readonly property string quickAddPlaceholder: {
        if (selectedDateKey === todayKey) return "Add: 1300 1630 lecture";
        const dt = CalLogic.parseDateKey(selectedDateKey);
        return "Add " + CalLogic.SHORT_DAYS[dt.getDay()] + " " + dt.getDate() + ": 1300 1630 lecture";
    }

    Timer {
        id: modeTransTimer
        interval: 260
        repeat: false
        onTriggered: card._modeTransitioning = false
    }

    Timer {
        id: inputErrTimer
        interval: 2800
        repeat: false
        onTriggered: card.inputError = ""
    }

    // Tracks current time AND handles midnight todayKey rollover
    Timer {
        id: nowTimer
        interval: 30000
        repeat: true
        running: IslandState.open && IslandState.activeTab === "system" && !DesktopService.fullscreenActive
        onTriggered: {
            const d = new Date();
            card.nowMinutes = d.getHours() * 60 + d.getMinutes();
            const nextToday = CalLogic.todayKey(d);
            if (nextToday !== card.todayKey) {
                const wasOnToday = (card.selectedDateKey === card.todayKey);
                card.todayKey = nextToday;
                if (wasOnToday) {
                    card.selectedDateKey = nextToday;
                    card.calYear = d.getFullYear();
                    card.calMonth = d.getMonth();
                }
            }
        }
    }

    function stepMonth(delta) {
        let m = card.calMonth + delta;
        let y = card.calYear;
        if (m < 0) { m = 11; y -= 1; }
        else if (m > 11) { m = 0; y += 1; }
        card.calYear = y;
        card.calMonth = m;
    }

    function stepDay(delta) {
        const dt = CalLogic.parseDateKey(card.selectedDateKey);
        dt.setDate(dt.getDate() + delta);
        card.calYear = dt.getFullYear();
        card.calMonth = dt.getMonth();
        card.selectedDateKey = CalLogic.formatDateKey(card.calYear, card.calMonth, dt.getDate());
    }

    function selectDateKey(dateKey, closeMonth) {
        const dt = CalLogic.parseDateKey(dateKey);
        card.selectedDateKey = CalLogic.formatDateKey(dt.getFullYear(), dt.getMonth(), dt.getDate());
        card.calYear = dt.getFullYear();
        card.calMonth = dt.getMonth();
        if (closeMonth && card.viewMode === "month") card.viewMode = "today";
        Qt.callLater(card.ensureNavFocus);
    }

    // Sync selectedDateKey when toggling from Month view back to Today view
    function toggleMonthToday() {
        if (card.viewMode === "month") {
            const selDt = CalLogic.parseDateKey(card.selectedDateKey);
            if (selDt.getFullYear() !== card.calYear || selDt.getMonth() !== card.calMonth) {
                const now = new Date();
                const isCurMonth = (card.calYear === now.getFullYear() && card.calMonth === now.getMonth());
                card.selectedDateKey = isCurMonth
                    ? card.todayKey
                    : CalLogic.formatDateKey(card.calYear, card.calMonth, 1);
            }
            card.viewMode = "today";
        } else {
            card.viewMode = "month";
        }
    }

    function resetToday() {
        const now = new Date();
        card.calYear = now.getFullYear();
        card.calMonth = now.getMonth();
        card.todayKey = CalLogic.todayKey(now);
        card.selectedDateKey = card.todayKey;
        card.nowMinutes = now.getHours() * 60 + now.getMinutes();
    }

    function refresh() {
        card.expandedFlagTime = "";
        card.cancelEditItem();
        card.resetToday();
        Qt.callLater(() => timeline.scrollTimelineSmart());
    }

    function clearHoverFocus() {
        card._hoverFocused = false;
    }

    function drainExternalCommands() {
        const queue = IslandState.calendarCommandQueue;
        if (!queue || queue.length === 0) return;
        IslandState.calendarCommandQueue = [];
        for (let i = 0; i < queue.length; i++) {
            const cmd = queue[i];
            if (!cmd || typeof cmd !== "object") continue;
            const kind = String(cmd.kind || "");
            if (kind === "set_view") {
                const v = String(cmd.view || "today");
                if (v === "today" || v === "month" || v === "repeat") {
                    card.cancelEditItem();
                    card.viewMode = v;
                    if (v === "today") Qt.callLater(() => timeline.scrollTimelineSmart());
                }
            } else if (kind === "navigate") {
                const dateStr = String(cmd.date || "");
                const step = String(cmd.step || "");
                const count = Math.max(1, Math.min(365, Math.floor(Number(cmd.count || 1))));
                const viewOpt = String(cmd.view || "");
                if (/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) {
                    card.selectDateKey(dateStr, false);
                } else if (step === "today") {
                    card.resetToday();
                    card.viewMode = "today";
                    Qt.callLater(() => timeline.scrollTimelineSmart());
                } else if (step === "prev_day") {
                    card.stepDay(-count);
                } else if (step === "next_day") {
                    card.stepDay(count);
                } else if (step === "prev_week") {
                    card.stepDay(-7 * count);
                } else if (step === "next_week") {
                    card.stepDay(7 * count);
                } else if (step === "prev_month") {
                    card.stepMonth(-count);
                } else if (step === "next_month") {
                    card.stepMonth(count);
                }
                if (viewOpt === "today" || viewOpt === "month" || viewOpt === "repeat") {
                    card.cancelEditItem();
                    card.viewMode = viewOpt;
                    if (viewOpt === "today") Qt.callLater(() => timeline.scrollTimelineSmart());
                }
            } else if (kind === "scroll") {
                card.viewMode = "today";
                const hourVal = cmd.hour;
                const toVal = String(cmd.to || "");
                const dirVal = String(cmd.direction || "");
                const hoursVal = Number(cmd.hours || 4);
                Qt.callLater(() => {
                    if (hourVal !== undefined && hourVal !== null && !isNaN(Number(hourVal))) {
                        timeline.scrollToHour(Number(hourVal));
                    } else if (toVal.length > 0) {
                        timeline.scrollToPosition(toVal);
                    } else if (dirVal === "up" || dirVal === "down") {
                        const px = (Math.max(1, Math.min(12, hoursVal)) * 30) * (dirVal === "up" ? -1 : 1);
                        timeline.scrollByDelta(px);
                    }
                });
            }
        }
    }

    Connections {
        target: IslandState
        function onCalendarCommandSerialChanged() {
            card.drainExternalCommands();
        }
    }

    Component.onCompleted: {
        IslandState.calendarViewMode = card.viewMode;
        IslandState.calendarSelectedDate = card.selectedDateKey;
        if (IslandState.hasPendingCalendarCommand) {
            Qt.callLater(() => card.drainExternalCommands());
        }
    }

    function openRepeatFor(itemObj) {
        card._pendingRepeatObj = itemObj || null;
        card._pendingRepeatOpen = true;
        card.viewMode = "repeat";
        Qt.callLater(() => {
            if (repeatLoader.item && card._pendingRepeatOpen) {
                card._pendingRepeatOpen = false;
                repeatLoader.item.openRepeatEditor(card._pendingRepeatObj);
                card._pendingRepeatObj = null;
            }
        });
    }

    function startEditItem(itemObj) {
        if (!itemObj) return;
        card.editingItemId = String(itemObj.id || "");
        card.editingItemObj = itemObj;
        card.pickedColor = itemObj.color || Theme.accent;
        card.colorPickerOpen = false;
        quickAddBar.setInputText(CalLogic.formatItemForEdit(itemObj), true);
        IslandState.navZone = "content";
    }

    function cancelEditItem() {
        card.editingItemId = "";
        card.editingItemObj = null;
        card.colorPickerOpen = false;
        card.inputError = "";
        inputErrTimer.stop();
        quickAddBar.clearAndBlur();
        if (IslandState.navZone === "content") IslandState.navZone = "main";
    }

    function handleQuickSubmit(rawText) {
        const parsed = CalLogic.parseQuickTaskText(rawText);
        const err = CalLogic.validateParsedEvent(parsed);
        if (err) {
            card.inputError = err;
            inputErrTimer.restart();
            return;
        }
        card.inputError = "";
        inputErrTimer.stop();
        card.colorPickerOpen = false;

        if (card.editingItemId !== "" && card.editingItemObj) {
            const orig = card.editingItemObj;
            CalendarService.upsertCalendarItem({
                id: orig.id,
                title: parsed.title,
                color: String(card.pickedColor || orig.color || Theme.accent),
                gcal: !!orig.gcal,
                date: orig.date || card.selectedDateKey,
                start: parsed.start,
                end: parsed.end,
                note: orig.note || "",
                tag: orig.tag || "",
                slots: orig.slots || [],
                doneDates: orig.doneDates || ({})
            });
            card.editingItemId = "";
            card.editingItemObj = null;
        } else {
            CalendarService.upsertCalendarItem({
                id: "cal-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
                title: parsed.title,
                color: String(card.pickedColor || Theme.accent),
                gcal: false,
                date: card.selectedDateKey,
                start: parsed.start,
                end: parsed.end,
                note: "",
                tag: "",
                slots: [],
                doneDates: ({})
            });
        }
        quickAddBar.clearAndBlur();
        if (calCardHover.hovered) Qt.callLater(card.ensureNavFocus);
        else if (IslandState.navZone === "content") IslandState.navZone = "main";
    }

    function ensureNavFocus() {
        if (!IslandState.open || IslandState.activeTab !== "system") return;
        if (!calCardHover.hovered) return;
        if (card.viewMode === "repeat") return;
        if (quickAddBar.inputFocused || card.externalInputFocused || card.editingItemId !== "") return;
        card._hoverFocused = true;
        IslandState.navZone = "content";
        calNavHost.forceActiveFocus();
    }

    function handleEscape() {
        if (card.viewMode === "repeat" && repeatLoader.item) {
            if (repeatLoader.item.specEditing) { repeatLoader.item.closeSpecialEditor(); return true; }
            if (repeatLoader.item.repEditing) { repeatLoader.item.closeRepeatEditor(); return true; }
            card.viewMode = "today";
            return true;
        }
        if (card.colorPickerOpen) { card.colorPickerOpen = false; return true; }
        if (card.expandedFlagTime !== "") { card.expandedFlagTime = ""; return true; }
        if (card.editingItemId !== "") { card.cancelEditItem(); return true; }
        if (card._hoverFocused) {
            card._hoverFocused = false;
            if (IslandState.navZone === "content") IslandState.navZone = "main";
            return true;
        }
        return false;
    }

    onSelectedDateKeyChanged: {
        IslandState.calendarSelectedDate = card.selectedDateKey;
        card.expandedFlagTime = "";
        Qt.callLater(() => timeline.scrollTimelineSmart());
    }

    onViewModeChanged: {
        IslandState.calendarViewMode = card.viewMode;
        card._modeTransitioning = true;
        modeTransTimer.restart();
        if (viewMode === "today") Qt.callLater(() => timeline.scrollTimelineSmart());
        if (viewMode !== "repeat") Qt.callLater(card.ensureNavFocus);
    }

    Layout.minimumWidth: 316
    Layout.preferredWidth: 316
    Layout.maximumWidth: 316
    Layout.fillHeight: true
    radius: 13
    color: Theme.surfaceCard
    clip: true

    HoverHandler {
        id: calCardHover
        onHoveredChanged: {
            if (hovered) {
                card.ensureNavFocus();
            } else if (card._hoverFocused) {
                card._hoverFocused = false;
                if (card.viewMode !== "repeat" && !quickAddBar.inputFocused && !card.externalInputFocused && card.editingItemId === "" && IslandState.navZone === "content") {
                    IslandState.navZone = "main";
                }
            }
        }
    }

    Item {
        id: calNavHost
        focus: false
        Keys.onPressed: event => {
            if (card.viewMode === "repeat" || quickAddBar.inputFocused || card.externalInputFocused) return;
            if (event.modifiers & Qt.AltModifier) {
                const tabMap = {};
                tabMap[Qt.Key_1] = "search"; tabMap[Qt.Key_2] = "agents"; tabMap[Qt.Key_3] = "chat";
                tabMap[Qt.Key_4] = "system"; tabMap[Qt.Key_5] = "apps"; tabMap[Qt.Key_6] = "focus"; tabMap[Qt.Key_7] = "clip";
                if (tabMap[event.key]) {
                    event.accepted = true;
                    card._hoverFocused = false;
                    IslandState.navZone = "main";
                    IslandState.switchTab(tabMap[event.key]);
                    return;
                }
                if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                    event.accepted = true;
                    card._hoverFocused = false;
                    IslandState.navZone = "main";
                    IslandState.stepMainTab(event.key === Qt.Key_Left ? -1 : 1);
                    return;
                }
            }
            if (event.key === Qt.Key_Left) { event.accepted = true; card.stepDay(-1); }
            else if (event.key === Qt.Key_Right) { event.accepted = true; card.stepDay(1); }
            else if (event.key === Qt.Key_Up) { event.accepted = true; if (card.viewMode === "month") card.stepDay(-7); }
            else if (event.key === Qt.Key_Down) { event.accepted = true; if (card.viewMode === "month") card.stepDay(7); }
            else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && card.viewMode === "month") {
                event.accepted = true; card.toggleMonthToday();
            } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                event.accepted = true; card.toggleMonthToday();
            } else if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                card._hoverFocused = false;
                if (IslandState.navZone === "content") IslandState.navZone = "main";
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.spaceMd
        spacing: 8

        // Header: Month Year ⌄ · Today? · EN/TH · ‹ › · Repeat
        RowLayout {
            Layout.fillWidth: true
            Layout.minimumHeight: 24
            Layout.preferredHeight: 24
            Layout.maximumHeight: 24
            spacing: Theme.spaceXs

            Rectangle {
                Layout.leftMargin: -5
                Layout.preferredWidth: calMonthToggleRow.implicitWidth + 10
                implicitWidth: calMonthToggleRow.implicitWidth + 10
                implicitHeight: 24
                radius: Theme.radiusSm
                color: calTitleMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.10) : "transparent"

                Row {
                    id: calMonthToggleRow
                    anchors.left: parent.left
                    anchors.leftMargin: 5
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 5

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: card.viewMode === "repeat"
                            ? ((repeatLoader.item && repeatLoader.item.activeTab === "special") ? "Special" : "Repeating")
                            : card.headerMonthYear
                        color: calTitleMouse.containsMouse ? Theme.accent : Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: Font.Bold
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: card.viewMode === "month" ? "󰅃" : (card.viewMode === "repeat" ? "󰅁" : "󰅀")
                        color: calTitleMouse.containsMouse ? Theme.accent : Theme.textSecondary
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                    }
                }

                MouseArea {
                    id: calTitleMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (card.viewMode === "repeat") {
                            if (repeatLoader.item) {
                                repeatLoader.item.closeRepeatEditor();
                                repeatLoader.item.closeSpecialEditor();
                            }
                            card.viewMode = "today";
                        } else {
                            card.toggleMonthToday();
                        }
                        Qt.callLater(card.ensureNavFocus);
                    }
                }
            }

            Rectangle {
                visible: card.showingOtherDate && card.viewMode !== "repeat"
                implicitWidth: calTodayTxt.implicitWidth + 10
                implicitHeight: 18
                radius: 5
                color: Theme.alpha(Theme.accent, calTodayMouse.containsMouse ? 0.24 : 0.15)

                Text {
                    id: calTodayTxt
                    anchors.centerIn: parent
                    text: "Today"
                    color: Theme.accent
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                    font.weight: Font.Bold
                }

                MouseArea {
                    id: calTodayMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.resetToday()
                }
            }

            Item { Layout.fillWidth: true }

            // Compact clickable EN/TH layout pill
            Rectangle {
                implicitWidth: kbChipTxt.implicitWidth + 10
                implicitHeight: 22
                radius: Theme.radiusSm
                color: kbChipMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.16) : Theme.alpha(Theme.textPrimary, 0.09)
                Behavior on color { ColorAnimation { duration: 120 } }

                Text {
                    id: kbChipTxt
                    anchors.centerIn: parent
                    text: DesktopService.keyboardLayout
                    color: DesktopService.keyboardLayout === "TH" ? Theme.accent : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Bold
                }

                MouseArea {
                    id: kbChipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: DesktopService.switchKeyboardLayout()
                }
            }

            Rectangle {
                visible: card.viewMode !== "repeat"
                width: 22
                height: 22
                radius: Theme.radiusSm
                color: calPrevMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.16) : Theme.surfaceCard
                Text {
                    anchors.centerIn: parent
                    text: "󰅁"
                    color: calPrevMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }
                MouseArea {
                    id: calPrevMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (card.viewMode === "today") card.stepDay(-7);
                        else card.stepMonth(-1);
                        Qt.callLater(card.ensureNavFocus);
                    }
                }
            }

            Rectangle {
                visible: card.viewMode !== "repeat"
                width: 22
                height: 22
                radius: Theme.radiusSm
                color: calNextMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.16) : Theme.surfaceCard
                Text {
                    anchors.centerIn: parent
                    text: "󰅂"
                    color: calNextMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }
                MouseArea {
                    id: calNextMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (card.viewMode === "today") card.stepDay(7);
                        else card.stepMonth(1);
                        Qt.callLater(card.ensureNavFocus);
                    }
                }
            }

            Rectangle {
                width: 22
                height: 22
                radius: Theme.radiusSm
                color: card.viewMode === "repeat"
                    ? Theme.alpha(Theme.accent, 0.22)
                    : (calRepToggleMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.16) : Theme.surfaceCard)
                Behavior on color { ColorAnimation { duration: 120 } }
                Text {
                    anchors.centerIn: parent
                    text: "󰑖"
                    color: card.viewMode === "repeat" ? Theme.accent : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }
                MouseArea {
                    id: calRepToggleMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (card.viewMode === "repeat") {
                            if (repeatLoader.item) {
                                repeatLoader.item.closeRepeatEditor();
                                repeatLoader.item.closeSpecialEditor();
                            }
                            card.viewMode = "today";
                        } else {
                            card.viewMode = "repeat";
                        }
                    }
                }
            }
        }

        // Weekday Header + Month/Week Grid + Day Timeline + Quick-Add
        ColumnLayout {
            visible: card.viewMode !== "repeat"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.spaceXs

            Row {
                id: sharedWeekdayRow
                Layout.fillWidth: true
                Layout.minimumHeight: 16
                Layout.preferredHeight: 16
                Layout.maximumHeight: 16

                Repeater {
                    model: CalLogic.WEEKDAYS
                    delegate: Text {
                        required property var modelData
                        required property int index
                        readonly property int selDow: (CalLogic.parseDateKey(card.selectedDateKey).getDay() + 6) % 7
                        width: sharedWeekdayRow.width / 7
                        height: sharedWeekdayRow.height
                        verticalAlignment: Text.AlignVCenter
                        horizontalAlignment: Text.AlignHCenter
                        text: modelData
                        color: (card.viewMode === "today" && index === selDow) ? Theme.textPrimary : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: (card.viewMode === "today" && index === selDow) ? Font.DemiBold : Font.Medium
                    }
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                CalendarMonthGrid {
                    id: monthGrid
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    viewMode: card.viewMode
                    modeTransitioning: card._modeTransitioning
                    todayKey: card.todayKey
                    selectedDateKey: card.selectedDateKey
                    monthCells: card.monthCells
                    monthRows: card.monthRows
                    selectedWeekIndex: card.selectedWeekIndex
                    onDateSelected: (key, closeMonth) => card.selectDateKey(key, closeMonth)
                }

                ColumnLayout {
                    id: todayCol
                    readonly property bool shown: card.viewMode === "today"
                    anchors.top: monthGrid.bottom
                    anchors.topMargin: Theme.spaceSm
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    opacity: shown ? 1.0 : 0.0
                    visible: opacity > 0.01
                    enabled: shown
                    spacing: 8
                    clip: true
                    Behavior on opacity { NumberAnimation { duration: todayCol.shown ? 180 : 100; easing.type: Easing.OutCubic } }

                    CalendarDayTimeline {
                        id: timeline
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        selectedDateKey: card.selectedDateKey
                        todayKey: card.todayKey
                        nowMinutes: card.nowMinutes
                        dayData: card.dayData
                        expandedFlagTime: card.expandedFlagTime
                        selectedHoliday: card.selectedHoliday
                        selectedSpecials: card.selectedSpecials
                        onExpandedFlagToggled: key => card.expandedFlagTime = key
                        onEditItemRequested: (itemObj, isRep) => {
                            if (isRep) card.openRepeatFor(itemObj);
                            else card.startEditItem(itemObj);
                        }
                        onDeleteItemRequested: itemId => CalendarService.deleteCalendarItem(itemId)
                    }

                    CalendarQuickAddBar {
                        id: quickAddBar
                        isEditing: card.editingItemId !== ""
                        placeholder: card.quickAddPlaceholder
                        inputError: card.inputError
                        pickedColor: card.pickedColor
                        colorPickerOpen: card.colorPickerOpen
                        onTextEdited: {
                            if (card.inputError.length > 0) {
                                card.inputError = "";
                                inputErrTimer.stop();
                            }
                        }
                        onSubmitted: txt => card.handleQuickSubmit(txt)
                        onCancelRequested: card.cancelEditItem()
                        onColorPicked: col => {
                            card.pickedColor = col;
                            card.colorPickerOpen = false;
                        }
                        onCycleColor: delta => {
                            const pal = Theme.calPalette;
                            let idx = 0;
                            const cur = String(card.pickedColor).toLowerCase();
                            for (let i = 0; i < pal.length; i++) {
                                if (String(pal[i]).toLowerCase() === cur) { idx = i; break; }
                            }
                            card.pickedColor = pal[(idx + delta + pal.length) % pal.length];
                        }
                        onToggleColorPicker: card.colorPickerOpen = !card.colorPickerOpen
                    }
                }
            }
        }

        // Lazy-loaded Repeat & Special Manager
        Loader {
            id: repeatLoader
            visible: card.viewMode === "repeat"
            Layout.fillWidth: true
            Layout.fillHeight: true
            active: card.viewMode === "repeat"
            sourceComponent: CalendarRepeatManager {
                todayKey: card.todayKey
                selectedDateKey: card.selectedDateKey
                onEditorClosed: restoreHoverFocus => {
                    if (restoreHoverFocus) Qt.callLater(card.ensureNavFocus);
                    else if (!calCardHover.hovered && IslandState.navZone === "content") IslandState.navZone = "main";
                }
            }
            onLoaded: {
                if (card._pendingRepeatOpen) {
                    card._pendingRepeatOpen = false;
                    item.openRepeatEditor(card._pendingRepeatObj);
                    card._pendingRepeatObj = null;
                }
            }
        }
    }
}
