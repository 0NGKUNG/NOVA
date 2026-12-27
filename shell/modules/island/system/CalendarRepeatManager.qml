import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "../../../utils/CalendarLogic.js" as CalLogic

// Active | Archive | Special repeat manager with lazy loaders for editors.
Item {
    id: mgr

    property string todayKey: ""
    property string selectedDateKey: ""
    property string activeTab: "active" // "active" | "archive" | "special"
    property bool repEditing: false
    property bool specEditing: false
    property string confirmDeleteId: ""

    readonly property var activeRepeats: CalLogic.activeRepeats(CalendarService.calendarItems, mgr.todayKey)
    readonly property var endedRepeats: CalLogic.endedRepeats(CalendarService.calendarItems, mgr.todayKey)
    readonly property var specialItems: CalLogic.specialItems(CalendarService.calendarItems)
    property var _pendingRepObj: null
    property var _pendingSpecObj: null

    signal editorClosed(bool restoreHoverFocus)

    Timer {
        id: delConfirmTimer
        interval: 3000
        repeat: false
        onTriggered: mgr.confirmDeleteId = ""
    }

    function openRepeatEditor(itemObj) {
        mgr.specEditing = false;
        mgr._pendingRepObj = itemObj || null;
        mgr.repEditing = true;
        Qt.callLater(() => {
            if (repEditorLoader.item) repEditorLoader.item.load(mgr._pendingRepObj);
        });
    }

    function closeRepeatEditor() {
        mgr.repEditing = false;
        mgr._pendingRepObj = null;
        mgr.editorClosed(false);
    }

    function openSpecialEditor(itemObj) {
        mgr.activeTab = "special";
        mgr.repEditing = false;
        mgr._pendingSpecObj = itemObj || null;
        mgr.specEditing = true;
        Qt.callLater(() => {
            if (specEditorLoader.item) specEditorLoader.item.load(mgr._pendingSpecObj);
        });
    }

    function closeSpecialEditor() {
        mgr.specEditing = false;
        mgr._pendingSpecObj = null;
        mgr.editorClosed(true);
    }

    function archiveRepeatItem(itemObj) {
        if (!itemObj) return;
        const slots = CalLogic.toList(itemObj.slots).map(s => {
            const m = CalLogic.slotMeta(itemObj, s);
            return Object.assign({}, s, { note: CalLogic.encodeSlotMeta(m.from, m.until, m.skip, true) });
        });
        CalendarService.upsertCalendarItem(Object.assign({}, itemObj, { slots: slots }));
    }

    function restoreRepeatItem(itemObj) {
        if (!itemObj) return;
        const slots = CalLogic.toList(itemObj.slots).map(s => {
            const m = CalLogic.slotMeta(itemObj, s);
            const until = (m.until && m.until < mgr.todayKey) ? "" : m.until;
            return Object.assign({}, s, { note: CalLogic.encodeSlotMeta(m.from, until, m.skip, false) });
        });
        CalendarService.upsertCalendarItem(Object.assign({}, itemObj, { slots: slots }));
    }

    // List mode
    ColumnLayout {
        anchors.fill: parent
        visible: !mgr.repEditing && !mgr.specEditing
        spacing: Theme.spaceSm

        // Segmented sub-tabs
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 26
            radius: Theme.radiusMd
            color: Theme.alpha(Theme.textPrimary, 0.06)

            RowLayout {
                anchors.fill: parent
                anchors.margins: 2
                spacing: 2

                Repeater {
                    model: [
                        { id: "active",  label: "Active (" + mgr.activeRepeats.length + ")" },
                        { id: "archive", label: "Archive (" + mgr.endedRepeats.length + ")" },
                        { id: "special", label: "Special (" + mgr.specialItems.length + ")" }
                    ]

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool active: mgr.activeTab === modelData.id
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Theme.radiusSm
                        color: active
                            ? Theme.alpha(Theme.textPrimary, 0.14)
                            : (subTabM.containsMouse ? Theme.alpha(Theme.textPrimary, 0.07) : "transparent")
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Text {
                            anchors.centerIn: parent
                            text: parent.modelData.label
                            color: parent.active ? Theme.textPrimary : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: parent.active ? Font.DemiBold : Font.Medium
                        }

                        MouseArea {
                            id: subTabM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                mgr.confirmDeleteId = "";
                                delConfirmTimer.stop();
                                mgr.activeTab = parent.modelData.id;
                            }
                        }
                    }
                }
            }
        }

        Flickable {
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: width
            contentHeight: repListCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: repListCol
                readonly property bool inArchive: mgr.activeTab === "archive"
                readonly property bool inSpecial: mgr.activeTab === "special"
                readonly property var rows: inSpecial
                    ? mgr.specialItems
                    : (inArchive ? mgr.endedRepeats : mgr.activeRepeats)
                width: parent.width
                spacing: 5

                Repeater {
                    model: repListCol.rows

                    delegate: Rectangle {
                        id: repRow
                        required property var modelData
                        readonly property bool isArchived: repListCol.inArchive
                        readonly property bool isSpecial: repListCol.inSpecial
                        readonly property bool confirmingDelete: (isArchived || isSpecial) && mgr.confirmDeleteId === String((modelData && modelData.id) || "")
                        width: repListCol.width
                        height: 44
                        radius: 9
                        color: repRowHover.hovered ? Theme.alpha(Theme.textPrimary, 0.11) : Theme.alpha(Theme.textPrimary, 0.06)
                        opacity: isArchived ? 0.84 : 1.0
                        Behavior on color { ColorAnimation { duration: 110 } }

                        HoverHandler { id: repRowHover }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            readonly property var specParsed: repRow.isSpecial
                                ? CalLogic.parseSpecialTitle(repRow.modelData ? repRow.modelData.title : "")
                                : null

                            SpecialEventIcon {
                                visible: !!(parent.specParsed && parent.specParsed.emote.length > 0)
                                Layout.alignment: Qt.AlignVCenter
                                size: 16
                                emote: (parent.specParsed && parent.specParsed.emote) ? parent.specParsed.emote : ""
                                tintColor: (repRow.modelData && repRow.modelData.color) ? repRow.modelData.color : Theme.accent
                            }

                            Rectangle {
                                visible: !(parent.specParsed && parent.specParsed.emote.length > 0)
                                width: 8
                                height: 8
                                radius: 4
                                color: (repRow.modelData && repRow.modelData.color) ? repRow.modelData.color : Theme.accent
                            }

                            Column {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    width: parent.width
                                    text: repRow.isSpecial
                                        ? CalLogic.parseSpecialTitle(repRow.modelData ? repRow.modelData.title : "").title
                                        : String((repRow.modelData && repRow.modelData.title) || "Event")
                                    color: repRow.isArchived ? Theme.textSecondary : Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }

                                Text {
                                    width: parent.width
                                    text: repRow.isSpecial
                                        ? CalLogic.specialSummary(repRow.modelData)
                                        : CalLogic.repeatSummary(repRow.modelData)
                                    color: Theme.alpha(Theme.textSecondary, 0.60)
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        Rectangle {
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: repActRow.implicitWidth + 6
                            height: 26
                            radius: 7
                            color: Theme.surfaceOverlay
                            opacity: (repRowHover.hovered || repRow.confirmingDelete) ? 1.0 : 0.0
                            visible: opacity > 0.01
                            enabled: repRowHover.hovered || repRow.confirmingDelete
                            Behavior on opacity { NumberAnimation { duration: 110 } }

                            Row {
                                id: repActRow
                                anchors.centerIn: parent
                                spacing: 2

                                Rectangle {
                                    width: 20
                                    height: 20
                                    radius: 5
                                    color: repEditM.containsMouse ? Theme.alpha(Theme.accent, 0.22) : "transparent"
                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰏫"
                                        color: repEditM.containsMouse ? Theme.accent : Theme.textSecondary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 10
                                    }
                                    MouseArea {
                                        id: repEditM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (repRow.isSpecial) mgr.openSpecialEditor(repRow.modelData);
                                            else mgr.openRepeatEditor(repRow.modelData);
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: !repRow.isSpecial
                                    width: 20
                                    height: 20
                                    radius: 5
                                    color: repArchM.containsMouse ? Theme.alpha(repRow.isArchived ? Theme.green : Theme.yellow, 0.22) : "transparent"
                                    Text {
                                        anchors.centerIn: parent
                                        text: repRow.isArchived ? "󰑖" : "󱈎"
                                        color: repArchM.containsMouse ? (repRow.isArchived ? Theme.green : Theme.yellow) : Theme.textSecondary
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 11
                                    }
                                    MouseArea {
                                        id: repArchM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (repRow.isArchived) mgr.restoreRepeatItem(repRow.modelData);
                                            else mgr.archiveRepeatItem(repRow.modelData);
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: repRow.isArchived || repRow.isSpecial
                                    width: repRow.confirmingDelete ? 46 : 20
                                    height: 20
                                    radius: 5
                                    color: repRow.confirmingDelete
                                        ? Theme.alpha(Theme.red, 0.33)
                                        : (repDelM.containsMouse ? Theme.alpha(Theme.red, 0.22) : "transparent")
                                    Behavior on color { ColorAnimation { duration: 110 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: repRow.confirmingDelete ? "Delete?" : "×"
                                        color: (repRow.confirmingDelete || repDelM.containsMouse) ? Theme.red : Theme.textSecondary
                                        font.family: Theme.fontUI
                                        font.pixelSize: repRow.confirmingDelete ? 9 : 13
                                        font.weight: repRow.confirmingDelete ? Font.Bold : Font.Normal
                                    }
                                    MouseArea {
                                        id: repDelM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const id = String((repRow.modelData && repRow.modelData.id) || "");
                                            if (!id) return;
                                            if (repRow.confirmingDelete) {
                                                delConfirmTimer.stop();
                                                mgr.confirmDeleteId = "";
                                                CalendarService.deleteCalendarItem(id);
                                            } else {
                                                mgr.confirmDeleteId = id;
                                                delConfirmTimer.restart();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Item {
                    visible: repListCol.rows.length === 0
                    width: repListCol.width
                    height: 196

                    Column {
                        anchors.centerIn: parent
                        spacing: Theme.spaceSm
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: repListCol.inSpecial ? "󰦠" : (repListCol.inArchive ? "󱈎" : "󰑖")
                            color: Theme.alpha(Theme.textSecondary, 0.38)
                            font.family: Theme.fontIcon
                            font.pixelSize: 22
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: repListCol.inSpecial ? "No special dates" : (repListCol.inArchive ? "No archived repeats" : "No active repeats")
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            radius: 9
            color: repListCol.inSpecial
                ? Theme.alpha(Theme.mauve, addRepM.containsMouse ? 0.17 : 0.10)
                : Theme.alpha(Theme.accent, addRepM.containsMouse ? 0.16 : 0.09)
            Behavior on color { ColorAnimation { duration: 120 } }

            Text {
                anchors.centerIn: parent
                text: repListCol.inSpecial ? "+ Add special date" : "+ Add repeat"
                color: repListCol.inSpecial ? Theme.mauve : Theme.accent
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }
            MouseArea {
                id: addRepM
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (repListCol.inSpecial) mgr.openSpecialEditor(null);
                    else mgr.openRepeatEditor(null);
                }
            }
        }
    }

    Loader {
        id: repEditorLoader
        anchors.fill: parent
        active: mgr.repEditing
        sourceComponent: CalendarRepeatEditor {
            todayKey: mgr.todayKey
            selectedDateKey: mgr.selectedDateKey
            onClosed: mgr.closeRepeatEditor()
        }
        onLoaded: if (mgr.repEditing) item.load(mgr._pendingRepObj)
    }

    Loader {
        id: specEditorLoader
        anchors.fill: parent
        active: mgr.specEditing
        sourceComponent: CalendarSpecialEditor {
            selectedDateKey: mgr.selectedDateKey
            onClosed: mgr.closeSpecialEditor()
        }
        onLoaded: if (mgr.specEditing) item.load(mgr._pendingSpecObj)
    }
}
