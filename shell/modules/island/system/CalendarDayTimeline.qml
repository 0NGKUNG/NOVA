import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "../../../utils/CalendarLogic.js" as CalLogic

// Day agenda: holiday & special banners, compact untimed todos strip,
// and scrollable 24h timeline with true connected-component overlap columns + fixed topPad.
Item {
    id: tlRoot

    property string selectedDateKey: ""
    property string todayKey: ""
    property int nowMinutes: 0
    property var dayData: ({ schedule: [], todos: [] })
    property string expandedFlagTime: ""
    property var selectedHoliday: null
    property var selectedSpecials: []
    property bool _pendingSmartScroll: false
    property bool _smartScrollSettling: false

    Timer {
        id: smartScrollSettleTimer
        interval: 350
        repeat: false
        onTriggered: tlRoot._smartScrollSettling = false
    }

    readonly property int timelineStartHour: 0
    readonly property int timelineEndHour: 24
    readonly property int timelineEndMinutes: 23 * 60 + 59
    readonly property real hourHeight: 30.0
    readonly property real topPad: 24.0
    readonly property real laneLeft: 38.0
    readonly property var timelineData: CalLogic.splitTimeline(
        tlRoot.dayData ? tlRoot.dayData.schedule : [],
        String(Theme.accent),
        String(Theme.red)
    )
    readonly property var timelineHours: {
        const marks = [];
        for (let h = tlRoot.timelineStartHour; h < tlRoot.timelineEndHour; h++) marks.push(h * 60);
        marks.push(tlRoot.timelineEndMinutes);
        return marks;
    }

    signal expandedFlagToggled(string timeKey)
    signal editItemRequested(var itemObj, bool isRep)
    signal deleteItemRequested(string itemId)

    function timelineY(minutes) {
        const startMin = tlRoot.timelineStartHour * 60;
        const clamped = Math.max(startMin, Math.min(tlRoot.timelineEndMinutes, minutes));
        return ((clamped - startMin) / 60.0) * tlRoot.hourHeight;
    }

    function scrollTimelineSmart(fromSettle) {
        const viewH = calTimelineFlick.height;
        if (viewH <= 10 || calTimelineFlick.contentHeight <= 0) {
            tlRoot._pendingSmartScroll = true;
            return;
        }
        tlRoot._pendingSmartScroll = false;
        if (!fromSettle) {
            tlRoot._smartScrollSettling = true;
            smartScrollSettleTimer.restart();
        }
        const maxY = Math.max(0, calTimelineFlick.contentHeight - viewH);
        let targetMin = -1;
        if (tlRoot.selectedDateKey === tlRoot.todayKey) {
            targetMin = tlRoot.nowMinutes - 75;
        } else if (tlRoot.dayData && tlRoot.dayData.schedule && tlRoot.dayData.schedule.length > 0) {
            const firstMin = CalLogic.timeSortMinutes(tlRoot.dayData.schedule[0].start);
            if (firstMin < 24 * 60) targetMin = firstMin - 30;
        } else {
            targetMin = 8 * 60;
        }
        const y = targetMin >= 0 ? (tlRoot.topPad + tlRoot.timelineY(targetMin)) : 0;
        calTimelineFlick.contentY = Math.max(0, Math.min(maxY, y));
    }

    onVisibleChanged: {
        if (visible && (tlRoot._pendingSmartScroll || tlRoot._smartScrollSettling) && calTimelineFlick.height > 10) {
            Qt.callLater(() => tlRoot.scrollTimelineSmart(true));
        }
    }

    function scrollByDelta(deltaPx) {
        tlRoot._smartScrollSettling = false;
        smartScrollSettleTimer.stop();
        const maxY = Math.max(0, calTimelineFlick.contentHeight - calTimelineFlick.height);
        calTimelineFlick.contentY = Math.max(0, Math.min(maxY, calTimelineFlick.contentY + Number(deltaPx || 0)));
    }

    function scrollToHour(hourNum) {
        tlRoot._smartScrollSettling = false;
        smartScrollSettleTimer.stop();
        const maxY = Math.max(0, calTimelineFlick.contentHeight - calTimelineFlick.height);
        const h = Math.max(0, Math.min(23, Number(hourNum || 0)));
        const y = tlRoot.topPad + tlRoot.timelineY(h * 60);
        calTimelineFlick.contentY = Math.max(0, Math.min(maxY, y));
    }

    function scrollToPosition(pos) {
        const p = String(pos || "now").trim().toLowerCase();
        const maxY = Math.max(0, calTimelineFlick.contentHeight - calTimelineFlick.height);
        if (p === "top") {
            tlRoot._smartScrollSettling = false;
            smartScrollSettleTimer.stop();
            calTimelineFlick.contentY = 0;
        } else if (p === "bottom") {
            tlRoot._smartScrollSettling = false;
            smartScrollSettleTimer.stop();
            calTimelineFlick.contentY = maxY;
        } else {
            tlRoot.scrollTimelineSmart();
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 6

        // Subtle hairline divider
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            Layout.topMargin: 2
            color: Theme.alpha(Theme.textPrimary, 0.09)
        }

        // Thai / Global holiday & yearly special-date banners
        ColumnLayout {
            visible: tlRoot.selectedHoliday !== null || tlRoot.selectedSpecials.length > 0
            Layout.fillWidth: true
            spacing: 3

            Rectangle {
                visible: tlRoot.selectedHoliday !== null
                readonly property color holColor: (tlRoot.selectedHoliday && tlRoot.selectedHoliday.isPublic) ? Theme.red : Theme.yellow
                Layout.fillWidth: true
                Layout.preferredHeight: 22
                radius: Theme.radiusSm
                color: Theme.alpha(holColor, 0.15)

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 5

                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        width: 5
                        height: 5
                        radius: 2.5
                        color: parent.parent.holColor
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        text: tlRoot.selectedHoliday ? tlRoot.selectedHoliday.name : ""
                        color: (tlRoot.selectedHoliday && tlRoot.selectedHoliday.isPublic) ? Theme.redSoft : Theme.yellow
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                    }
                }
            }

            Repeater {
                model: tlRoot.selectedSpecials
                delegate: Rectangle {
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.preferredHeight: 22
                    radius: Theme.radiusSm
                    color: Theme.alpha(modelData.color, 0.15)

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 5

                        SpecialEventIcon {
                            visible: !!(modelData.emote && modelData.emote.length > 0)
                            Layout.alignment: Qt.AlignVCenter
                            size: 14
                            emote: modelData.emote || ""
                            tintColor: modelData.color
                        }

                        Rectangle {
                            visible: !(modelData.emote && modelData.emote.length > 0)
                            Layout.alignment: Qt.AlignVCenter
                            width: 5
                            height: 5
                            radius: 2.5
                            color: modelData.color
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                            text: modelData.title
                            color: modelData.color
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.DemiBold
                        }

                        Text {
                            visible: !!(modelData.yearsLabel && modelData.yearsLabel.length > 0)
                            Layout.alignment: Qt.AlignVCenter
                            verticalAlignment: Text.AlignVCenter
                            text: modelData.yearsLabel || ""
                            color: Theme.alpha(Theme.textSecondary, 0.60)
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                    }
                }
            }
        }

        // Compact untimed todos strip (makes untimed calendar items visible & actionable)
        Flow {
            visible: !!(tlRoot.dayData && tlRoot.dayData.todos && tlRoot.dayData.todos.length > 0)
            Layout.fillWidth: true
            spacing: 4

            Repeater {
                model: (tlRoot.dayData && tlRoot.dayData.todos) ? tlRoot.dayData.todos : []

                delegate: Rectangle {
                    id: todoChip
                    required property var modelData
                    readonly property var itemObj: modelData ? modelData.item : null
                    readonly property bool isDone: !!(modelData && modelData.done)
                    readonly property color chipCol: (itemObj && itemObj.color) ? itemObj.color : Theme.accent
                    implicitWidth: Math.min(tlRoot.width, todoRow.implicitWidth + 14)
                    height: 20
                    radius: Theme.radiusLg
                    color: Theme.alpha(todoChip.chipCol, todoChip.isDone ? 0.10 : 0.22)

                    RowLayout {
                        id: todoRow
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        spacing: 4

                        Rectangle {
                            width: 11
                            height: 11
                            radius: 5.5
                            color: todoChip.isDone ? todoChip.chipCol : "transparent"
                            border.width: todoChip.isDone ? 0 : 1
                            border.color: todoChip.chipCol

                            Text {
                                visible: todoChip.isDone
                                anchors.centerIn: parent
                                text: "✓"
                                color: Theme.textOnAccent
                                font.pixelSize: 7
                                font.weight: Font.Bold
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: if (todoChip.itemObj) CalendarService.toggleCalendarDoneKey(todoChip.itemObj.id, todoChip.modelData.doneKey)
                            }
                        }

                        Text {
                            Layout.maximumWidth: 160
                            text: String((todoChip.itemObj && todoChip.itemObj.title) || "Task")
                            color: todoChip.isDone ? Theme.textMuted : Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.strikeout: todoChip.isDone
                            elide: Text.ElideRight
                        }

                        Text {
                            text: "×"
                            color: todoDelMouse.containsMouse ? Theme.red : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            MouseArea {
                                id: todoDelMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: if (todoChip.itemObj) tlRoot.deleteItemRequested(todoChip.itemObj.id)
                            }
                        }
                    }
                }
            }
        }

        // Scrollable 24h timeline viewport
        Item {
            id: tlViewport
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            Flickable {
                id: calTimelineFlick
                anchors.fill: parent
                contentWidth: width
                contentHeight: tlRoot.topPad + ((tlRoot.timelineEndMinutes - tlRoot.timelineStartHour * 60) / 60.0) * tlRoot.hourHeight + 34
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                Component.onCompleted: Qt.callLater(tlRoot.scrollTimelineSmart)
                onMovementStarted: {
                    tlRoot._smartScrollSettling = false;
                    smartScrollSettleTimer.stop();
                }
                onHeightChanged: {
                    if ((tlRoot._pendingSmartScroll || tlRoot._smartScrollSettling) && height > 10 && contentHeight > 0) {
                        Qt.callLater(() => tlRoot.scrollTimelineSmart(true));
                    }
                }
                onContentHeightChanged: {
                    if ((tlRoot._pendingSmartScroll || tlRoot._smartScrollSettling) && height > 10 && contentHeight > 0) {
                        Qt.callLater(() => tlRoot.scrollTimelineSmart(true));
                    }
                }

                Item {
                    id: calTimelineCanvas
                    width: calTimelineFlick.width
                    height: calTimelineFlick.contentHeight

                    MouseArea {
                        anchors.fill: parent
                        onClicked: tlRoot.expandedFlagToggled("")
                    }

                    // start boundary
                    RowLayout {
                        x: 0
                        y: 1
                        width: calTimelineCanvas.width
                        height: 12
                        spacing: 6

                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.alpha(Theme.textPrimary, 0.11) }
                        Text { text: "start"; color: Theme.alpha(Theme.textSecondary, 0.35); font.family: Theme.fontIcon; font.pixelSize: 8 }
                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.alpha(Theme.textPrimary, 0.11) }
                    }

                    // end boundary
                    RowLayout {
                        x: 0
                        y: tlRoot.topPad + tlRoot.timelineY(tlRoot.timelineEndMinutes) + 17
                        width: calTimelineCanvas.width
                        height: 12
                        spacing: 6

                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.alpha(Theme.textPrimary, 0.11) }
                        Text { text: "end"; color: Theme.alpha(Theme.textSecondary, 0.35); font.family: Theme.fontIcon; font.pixelSize: 8 }
                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.alpha(Theme.textPrimary, 0.11) }
                    }

                    // Hour labels & hairlines
                    Repeater {
                        model: tlRoot.timelineHours

                        delegate: Item {
                            required property int modelData
                            x: 0
                            y: tlRoot.topPad + tlRoot.timelineY(modelData)
                            width: calTimelineCanvas.width
                            height: 1

                            Text {
                                x: 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData === tlRoot.timelineEndMinutes
                                    ? "23:59"
                                    : CalLogic.pad2(Math.floor(modelData / 60)) + ":00"
                                color: Theme.alpha(Theme.textSecondary, 0.47)
                                font.family: Theme.fontIcon
                                font.pixelSize: 8
                                opacity: (tlRoot.selectedDateKey === tlRoot.todayKey
                                    && Math.abs(modelData - tlRoot.nowMinutes) < 20) ? 0.0 : 1.0
                                Behavior on opacity { NumberAnimation { duration: 150 } }
                            }

                            Rectangle {
                                x: tlRoot.laneLeft - 2
                                width: calTimelineCanvas.width - tlRoot.laneLeft + 2
                                height: 1
                                color: Theme.alpha(Theme.textPrimary, 0.07)
                            }
                        }
                    }

                    // Range event blocks with true connected-component side-by-side columns
                    Repeater {
                        model: tlRoot.timelineData.ranges

                        delegate: Rectangle {
                            id: tlBlock
                            required property var modelData
                            readonly property var entry: modelData ? modelData.entry : null
                            readonly property var itemObj: entry ? entry.item : null
                            readonly property bool isRep: !!(entry && entry.isRep)
                            readonly property color baseCol: (modelData && modelData.color) ? modelData.color : Theme.accent
                            readonly property real blockY: tlRoot.topPad + tlRoot.timelineY(modelData ? modelData.startMin : 480)
                            readonly property real blockH: Math.max(24, ((modelData ? (modelData.endMin - modelData.startMin) : 60) / 60.0) * tlRoot.hourHeight - 2)
                            readonly property int colIdx: (modelData && modelData.col) ? modelData.col : 0
                            readonly property int colCnt: Math.max(1, (modelData && modelData.cols) ? modelData.cols : 1)
                            readonly property bool hasStartFlag: !!(modelData && modelData.hasStartFlag)
                            readonly property real laneW: calTimelineCanvas.width - tlRoot.laneLeft - 1
                            readonly property real colW: tlBlock.laneW / tlBlock.colCnt
                            readonly property real baseTopMargin: tlBlock.hasStartFlag ? 14 : 6
                            readonly property real stickyReserve: (tlBlock.blockH >= 34 && tlBlock.subDetail.length > 0) ? 34 : 22
                            readonly property real stickyOffset: Math.max(0, Math.min(Math.max(0, blockH - baseTopMargin - stickyReserve), calTimelineFlick.contentY - (blockY + 1)))
                            readonly property color effectiveCol: (colIdx > 0 && String(baseCol).toLowerCase() === String(Theme.accent).toLowerCase())
                                ? Theme.calPalette[colIdx % Theme.calPalette.length]
                                : baseCol
                            readonly property string subDetail: {
                                if (!itemObj) return "";
                                if (itemObj.note && String(itemObj.note).trim().length > 0) return String(itemObj.note).trim();
                                if (itemObj.tag && String(itemObj.tag).trim().length > 0) return String(itemObj.tag).trim();
                                return "";
                            }

                            x: tlRoot.laneLeft + colIdx * colW
                            y: blockY + 1
                            width: Math.max(48, colW - (colCnt > 1 ? 2 : 0))
                            height: blockH
                            radius: Theme.radiusMd
                            color: Theme.alpha(effectiveCol, 0.46)
                            border.width: 0
                            clip: true
                            z: 2 + colIdx

                            HoverHandler { id: tlBlockHover }

                            ColumnLayout {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.leftMargin: 10
                                anchors.rightMargin: 8
                                anchors.topMargin: tlBlock.baseTopMargin + tlBlock.stickyOffset
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Text {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: String((tlBlock.itemObj && tlBlock.itemObj.title) || "Event")
                                        color: Theme.textPrimary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }

                                    Rectangle {
                                        opacity: tlBlockHover.hovered ? 1.0 : 0.0
                                        enabled: tlBlockHover.hovered
                                        width: 16
                                        height: 16
                                        radius: Theme.radiusXs
                                        color: tlEditMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.22) : Theme.alpha(Theme.textOnAccent, 0.11)

                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰏫"
                                            color: Theme.textPrimary
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 9
                                        }

                                        MouseArea {
                                            id: tlEditMouse
                                            anchors.fill: parent
                                            enabled: parent.enabled
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: tlRoot.editItemRequested(tlBlock.itemObj, tlBlock.isRep)
                                        }
                                    }

                                    Rectangle {
                                        visible: !tlBlock.isRep
                                        opacity: tlBlockHover.hovered ? 1.0 : 0.0
                                        enabled: !tlBlock.isRep && tlBlockHover.hovered
                                        width: 16
                                        height: 16
                                        radius: Theme.radiusXs
                                        color: tlDelMouse.containsMouse ? Theme.alpha(Theme.red, 0.27) : Theme.alpha(Theme.textOnAccent, 0.11)

                                        Text {
                                            anchors.centerIn: parent
                                            text: "×"
                                            color: Theme.textPrimary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 12
                                            font.weight: Font.Medium
                                        }

                                        MouseArea {
                                            id: tlDelMouse
                                            anchors.fill: parent
                                            enabled: parent.enabled
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: tlRoot.deleteItemRequested(tlBlock.itemObj.id)
                                        }
                                    }
                                }

                                Text {
                                    visible: tlBlock.blockH >= 34 && tlBlock.subDetail.length > 0
                                    Layout.fillWidth: true
                                    text: tlBlock.subDetail
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 8
                                    elide: Text.ElideRight
                                }

                                Item { Layout.fillHeight: true }
                            }
                        }
                    }

                    // Single-time event chips & merged checklist card
                    Repeater {
                        model: tlRoot.timelineData.flags

                        delegate: Item {
                            id: flagNode
                            required property var modelData
                            readonly property var entries: (modelData && modelData.entries && modelData.entries.length > 0) ? modelData.entries : []
                            readonly property bool isMerged: entries.length > 1
                            readonly property string timeKey: String((modelData && modelData.timeLabel) || "")
                            readonly property bool isExpanded: tlRoot.expandedFlagTime === timeKey
                            readonly property bool inRange: !!(modelData && modelData.inRange)
                            readonly property color rawCol: (modelData && modelData.color) ? modelData.color : Theme.green
                            readonly property color flagCol: (inRange && String(rawCol).toLowerCase() === String((modelData && modelData.rangeColor) || "").toLowerCase())
                                ? Theme.peach
                                : rawCol
                            readonly property var firstEntry: entries.length > 0 ? entries[0] : null
                            readonly property var firstItem: firstEntry ? firstEntry.item : null
                            readonly property real sideIndent: inRange ? 12 : 0

                            x: tlRoot.laneLeft + sideIndent
                            y: tlRoot.topPad + tlRoot.timelineY(modelData ? modelData.startMin : 480) - 10
                            width: calTimelineCanvas.width - tlRoot.laneLeft - 1 - sideIndent * 2
                            height: isExpanded ? (24 + flagExpandCard.implicitHeight) : 20
                            z: isExpanded ? 10 : (flagHover.hovered ? 8 : 6)

                            HoverHandler { id: flagHover }

                            Rectangle {
                                x: 0
                                y: 0
                                height: 20
                                width: Math.min(parent.width, flagPillRow.implicitWidth + 16)
                                radius: Theme.radiusLg
                                color: Theme.alpha(flagNode.flagCol, flagNode.inRange ? 0.62 : 0.46)
                                border.width: 0

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: flagNode.isMerged ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    onClicked: {
                                        if (flagNode.isMerged) {
                                            tlRoot.expandedFlagToggled(flagNode.isExpanded ? "" : flagNode.timeKey);
                                        }
                                    }
                                }

                                RowLayout {
                                    id: flagPillRow
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 6
                                    spacing: 5

                                    Rectangle {
                                        Layout.minimumWidth: 6
                                        Layout.preferredWidth: 6
                                        Layout.maximumWidth: 6
                                        Layout.minimumHeight: 6
                                        Layout.preferredHeight: 6
                                        Layout.maximumHeight: 6
                                        radius: 3
                                        color: Theme.textPrimary
                                    }

                                    Text {
                                        text: {
                                            if (!flagNode.firstItem) return flagNode.timeKey;
                                            const ttl = String(flagNode.firstItem.title || "Event");
                                            return flagNode.isMerged ? (ttl + " (+" + (flagNode.entries.length - 1) + ")") : ttl;
                                        }
                                        color: Theme.textPrimary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                        Layout.maximumWidth: 168
                                    }

                                    Rectangle {
                                        visible: !flagNode.isMerged && !!flagNode.firstEntry
                                        opacity: flagHover.hovered ? 1.0 : 0.0
                                        enabled: !flagNode.isMerged && !!flagNode.firstEntry && flagHover.hovered
                                        width: 13
                                        height: 13
                                        radius: 3
                                        color: flEditMouse.containsMouse ? Theme.alpha(Theme.accent, 0.25) : "transparent"

                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰏫"
                                            color: flEditMouse.containsMouse ? Theme.accent : Theme.textSecondary
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 8
                                        }

                                        MouseArea {
                                            id: flEditMouse
                                            anchors.fill: parent
                                            enabled: parent.enabled
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: tlRoot.editItemRequested(flagNode.firstItem, !!(flagNode.firstEntry && flagNode.firstEntry.isRep))
                                        }
                                    }

                                    Rectangle {
                                        visible: !flagNode.isMerged && !!(flagNode.firstEntry && !flagNode.firstEntry.isRep)
                                        opacity: flagHover.hovered ? 1.0 : 0.0
                                        enabled: !flagNode.isMerged && !!(flagNode.firstEntry && !flagNode.firstEntry.isRep) && flagHover.hovered
                                        width: 13
                                        height: 13
                                        radius: 3
                                        color: flDelMouse.containsMouse ? Theme.alpha(Theme.red, 0.25) : "transparent"

                                        Text {
                                            anchors.centerIn: parent
                                            text: "×"
                                            color: flDelMouse.containsMouse ? Theme.red : Theme.textSecondary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 10
                                        }

                                        MouseArea {
                                            id: flDelMouse
                                            anchors.fill: parent
                                            enabled: parent.enabled
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: tlRoot.deleteItemRequested(flagNode.firstItem.id)
                                        }
                                    }

                                    Text {
                                        visible: flagNode.isMerged
                                        text: flagNode.isExpanded ? "󰅃" : "󰅀"
                                        color: flagNode.flagCol
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 9
                                    }
                                }
                            }

                            Rectangle {
                                id: flagExpandCard
                                visible: flagNode.isMerged && flagNode.isExpanded
                                x: 2
                                y: 20
                                width: parent.width - 6
                                implicitHeight: flagExpandCol.implicitHeight + 8
                                radius: Theme.radiusMd
                                color: Theme.glassBar
                                border.width: 0

                                Column {
                                    id: flagExpandCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 4
                                    spacing: 2

                                    Repeater {
                                        model: flagNode.entries

                                        delegate: Item {
                                            id: feRow
                                            required property var modelData
                                            readonly property var itemObj: modelData ? modelData.item : null
                                            readonly property bool isRep: !!(modelData && modelData.isRep)

                                            width: flagExpandCol.width
                                            height: 22

                                            HoverHandler { id: feHover }

                                            Rectangle {
                                                anchors.fill: parent
                                                radius: 5
                                                color: feHover.hovered ? Theme.alpha(Theme.textPrimary, 0.08) : "transparent"
                                            }

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 4
                                                anchors.rightMargin: 3
                                                spacing: 6

                                                Rectangle {
                                                    width: 6
                                                    height: 6
                                                    radius: 3
                                                    color: (feRow.itemObj && feRow.itemObj.color) ? feRow.itemObj.color : flagNode.flagCol
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    text: String((feRow.itemObj && feRow.itemObj.title) || "Event")
                                                    color: Theme.textPrimary
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 10
                                                    elide: Text.ElideRight
                                                }

                                                Rectangle {
                                                    visible: feHover.hovered
                                                    width: 16
                                                    height: 16
                                                    radius: Theme.radiusXs
                                                    color: feEditMouse.containsMouse ? Theme.alpha(Theme.accent, 0.21) : "transparent"

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: "󰏫"
                                                        color: feEditMouse.containsMouse ? Theme.accent : Theme.textSecondary
                                                        font.family: Theme.fontIcon
                                                        font.pixelSize: 9
                                                    }

                                                    MouseArea {
                                                        id: feEditMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: tlRoot.editItemRequested(feRow.itemObj, feRow.isRep)
                                                    }
                                                }

                                                Rectangle {
                                                    visible: !feRow.isRep && feHover.hovered
                                                    width: 16
                                                    height: 16
                                                    radius: Theme.radiusXs
                                                    color: feDelMouse.containsMouse ? Theme.alpha(Theme.red, 0.21) : "transparent"

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: "×"
                                                        color: feDelMouse.containsMouse ? Theme.red : Theme.textSecondary
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 12
                                                    }

                                                    MouseArea {
                                                        id: feDelMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: tlRoot.deleteItemRequested(feRow.itemObj.id)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Live "Now" indicator
                    Item {
                        visible: tlRoot.selectedDateKey === tlRoot.todayKey
                        x: 0
                        y: tlRoot.topPad + tlRoot.timelineY(tlRoot.nowMinutes) - 7
                        width: calTimelineCanvas.width
                        height: 14
                        z: 7

                        Text {
                            x: 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: CalLogic.formatNowLabel(tlRoot.nowMinutes)
                            color: Theme.peach
                            font.family: Theme.fontIcon
                            font.pixelSize: 8
                            font.weight: Font.Bold
                        }

                        Rectangle {
                            x: tlRoot.laneLeft - 5
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6
                            height: 6
                            radius: 3
                            color: Theme.peach
                        }

                        Rectangle {
                            x: tlRoot.laneLeft
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - tlRoot.laneLeft
                            height: 1.5
                            color: Theme.peach
                        }
                    }
                }
            }

            NumberAnimation {
                id: tlJumpAnim
                target: calTimelineFlick
                property: "contentY"
                duration: 220
                easing.type: Easing.OutCubic
            }

            function nextAfterNow() {
                if (tlRoot.selectedDateKey !== tlRoot.todayKey) return null;
                const list = (tlRoot.dayData && tlRoot.dayData.schedule && tlRoot.dayData.schedule.length > 0) ? tlRoot.dayData.schedule : [];
                const viewBot = calTimelineFlick.contentY + calTimelineFlick.height;
                const hits = [];
                for (let i = 0; i < list.length; i++) {
                    const entry = list[i];
                    if (!entry) continue;
                    const stMin = CalLogic.timeSortMinutes(entry.start);
                    if (stMin >= 24 * 60 || stMin <= tlRoot.nowMinutes) continue;
                    const yTop = tlRoot.topPad + tlRoot.timelineY(stMin);
                    if (yTop > viewBot - 6) {
                        hits.push({ entry: entry, stMin: stMin, y: yTop });
                    }
                }
                if (hits.length === 0) return null;
                hits.sort((a, b) => a.stMin - b.stMin);
                const first = hits[0];
                return {
                    count: hits.length,
                    color: (first.entry.item && first.entry.item.color) ? first.entry.item.color : Theme.peach,
                    targetY: Math.max(0, Math.min(Math.max(0, calTimelineFlick.contentHeight - calTimelineFlick.height), first.y - 24))
                };
            }

            function nowOffscreenDir() {
                if (tlRoot.selectedDateKey !== tlRoot.todayKey) return "";
                const nowY = tlRoot.topPad + tlRoot.timelineY(tlRoot.nowMinutes);
                if (nowY < calTimelineFlick.contentY + 6) return "up";
                if (nowY > calTimelineFlick.contentY + calTimelineFlick.height - 6) return "down";
                return "";
            }

            // Bottom-left "↑/↓ Now" pill (includes fixed topPad in jump target)
            Rectangle {
                id: tlNowPill
                readonly property string dir: tlViewport.nowOffscreenDir()
                property string _lastDir: "up"
                onDirChanged: { if (dir !== "") _lastDir = dir; }

                x: tlRoot.laneLeft
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 4
                width: 46
                height: 20
                radius: Theme.radiusLg
                color: tlNowMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.10) : Theme.alpha(Theme.textPrimary, 0.07)
                opacity: dir !== "" ? 1.0 : 0.0
                visible: opacity > 0.01
                enabled: dir !== ""
                z: 15
                Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 110 } }

                Row {
                    anchors.centerIn: parent
                    spacing: 4

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: tlNowPill._lastDir === "up" ? "↑" : "↓"
                        color: Theme.peach
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Now"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }

                MouseArea {
                    id: tlNowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const maxY = Math.max(0, calTimelineFlick.contentHeight - calTimelineFlick.height);
                        const target = tlRoot.topPad + tlRoot.timelineY(tlRoot.nowMinutes - 75);
                        tlJumpAnim.to = Math.max(0, Math.min(maxY, target));
                        tlJumpAnim.restart();
                    }
                }
            }

            // Bottom-right "↓ N" upcoming event pill
            Rectangle {
                id: tlNextPill
                readonly property var info: tlViewport.nextAfterNow()
                property var _lastInfo: null
                onInfoChanged: { if (info !== null) _lastInfo = info; }

                anchors.right: parent.right
                anchors.rightMargin: 2
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 4
                width: 34
                height: 20
                radius: Theme.radiusLg
                color: Theme.alpha(Theme.textPrimary, 0.07)
                opacity: info !== null ? 1.0 : 0.0
                visible: opacity > 0.01 && _lastInfo !== null
                enabled: info !== null
                z: 15
                Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                Row {
                    anchors.centerIn: parent
                    spacing: 4

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "↓"
                        color: tlNextPill._lastInfo ? tlNextPill._lastInfo.color : Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 10
                        horizontalAlignment: Text.AlignHCenter
                        text: tlNextPill._lastInfo ? String(tlNextPill._lastInfo.count) : ""
                        color: Theme.textPrimary
                        font.family: Theme.fontIcon
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (!tlNextPill.info) return;
                        tlJumpAnim.to = tlNextPill.info.targetY;
                        tlJumpAnim.restart();
                    }
                }
            }
        }
    }
}
