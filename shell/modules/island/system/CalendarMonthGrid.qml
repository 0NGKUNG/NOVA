import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "../../../utils/CalendarLogic.js" as CalLogic

// Stationary Mon–Sun weekday row + smooth 6-row accordion month/week grid.
// Backed by O(N) CalendarLogic.buildDateIndex() and HolidayService.
Column {
    id: grid

    property string viewMode: "today"
    property bool modeTransitioning: false
    property string todayKey: ""
    property string selectedDateKey: ""
    property var monthCells: []
    property var monthRows: []
    property int selectedWeekIndex: 0

    signal dateSelected(string dateKey, bool closeMonth)

    readonly property var dateIndex: CalLogic.buildDateIndex(
        CalendarService.calendarItems,
        grid.monthCells,
        grid.todayKey,
        String(Theme.accent),
        String(Theme.mauve)
    )

    width: parent ? parent.width : 296
    spacing: 0

    Repeater {
        model: grid.monthRows

        delegate: Item {
            id: weekRowSlot
            required property var modelData
            required property int index
            readonly property bool isMonthMode: grid.viewMode === "month"
            readonly property bool isSelectedWeek: index === grid.selectedWeekIndex
            readonly property bool rowVisible: isMonthMode || isSelectedWeek
            readonly property real targetH: rowVisible ? (isMonthMode ? 45 : 40) : 0

            width: grid.width
            height: targetH
            opacity: rowVisible ? 1.0 : 0.0
            visible: height > 0.5 || opacity > 0.01
            enabled: rowVisible
            clip: true

            Behavior on height {
                enabled: grid.modeTransitioning
                NumberAnimation { duration: 220; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
            }
            Behavior on opacity {
                enabled: grid.modeTransitioning
                NumberAnimation { duration: weekRowSlot.rowVisible ? 180 : 110; easing.type: Easing.OutCubic }
            }

            Row {
                id: weekRowInner
                anchors.top: parent.top
                anchors.topMargin: weekRowSlot.isMonthMode ? 4 : 2
                anchors.left: parent.left
                anchors.right: parent.right
                height: 36

                Repeater {
                    model: weekRowSlot.modelData

                    delegate: Item {
                        id: dayCellWrap
                        required property var modelData
                        readonly property string key: String(modelData.key || "")
                        readonly property bool isToday: key === grid.todayKey
                        readonly property bool isSelected: key === grid.selectedDateKey
                        readonly property var holiday: HolidayService.getHoliday(key)
                        readonly property bool isPublicHoliday: !!(holiday && holiday.isPublic)
                        readonly property bool isObservance: !!(holiday && !holiday.isPublic)
                        readonly property var specials: grid.dateIndex.specialsByDate[key] || []
                        readonly property bool hasSpecial: specials.length > 0
                        readonly property color specialColor: hasSpecial ? specials[0].color : Theme.mauve
                        readonly property string specialEmote: {
                            for (let si = 0; si < specials.length; si++) {
                                if (specials[si].emote) return specials[si].emote;
                            }
                            return "";
                        }
                        readonly property var dots: grid.dateIndex.dotsByDate[key] || []

                        width: weekRowInner.width / 7
                        height: weekRowInner.height

                        Rectangle {
                            anchors.centerIn: parent
                            width: 36
                            height: 36
                            radius: Theme.radiusLg
                            color: dayCellWrap.isSelected
                                ? Theme.alpha(Theme.textPrimary, 0.16)
                                : (dayCellMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.10) : "transparent")
                            border.width: 0
                            Behavior on color { ColorAnimation { duration: 110 } }

                            SpecialEventIcon {
                                visible: dayCellWrap.specialEmote.length > 0
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: -1
                                anchors.rightMargin: -1
                                size: 12
                                emote: dayCellWrap.specialEmote
                                tintColor: dayCellWrap.specialColor
                                opacity: dayCellWrap.modelData.muted ? 0.45 : 1.0
                            }

                            Text {
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: -2
                                text: String(dayCellWrap.modelData.day)
                                color: dayCellWrap.isSelected
                                    ? Theme.textPrimary
                                    : (dayCellWrap.isToday
                                        ? Theme.accent
                                        : (dayCellWrap.modelData.muted
                                            ? (dayCellWrap.isPublicHoliday
                                                ? Theme.alpha(Theme.red, 0.35)
                                                : (dayCellWrap.hasSpecial
                                                    ? Theme.alpha(dayCellWrap.specialColor, 0.35)
                                                    : (dayCellWrap.isObservance
                                                        ? Theme.alpha(Theme.yellow, 0.35)
                                                        : Theme.alpha(Theme.textSecondary, 0.28))))
                                            : (dayCellWrap.isPublicHoliday
                                                ? Theme.redSoft
                                                : (dayCellWrap.hasSpecial
                                                    ? dayCellWrap.specialColor
                                                    : (dayCellWrap.isObservance ? Theme.yellow : Theme.textPrimary)))))
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: (dayCellWrap.isToday || dayCellWrap.isSelected) ? Font.Bold : Font.DemiBold
                                Behavior on color { ColorAnimation { duration: 110 } }
                            }

                            Row {
                                visible: dayCellWrap.dots.length > 0
                                opacity: dayCellWrap.modelData.muted ? 0.35 : 1.0
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 4.5
                                spacing: 2

                                Repeater {
                                    model: dayCellWrap.dots
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: 3.5
                                        height: 3.5
                                        radius: 1.75
                                        color: modelData
                                    }
                                }
                            }

                            MouseArea {
                                id: dayCellMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const k = dayCellWrap.key;
                                    const closeMonth = (grid.viewMode === "month");
                                    Qt.callLater(() => grid.dateSelected(k, closeMonth));
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
