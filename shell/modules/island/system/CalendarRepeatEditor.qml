import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "../../../utils/CalendarLogic.js" as CalLogic

// Lazy-loaded in-place editor for weekly repeating calendar events.
ColumnLayout {
    id: editor

    property var editObj: null
    property string todayKey: ""
    property string selectedDateKey: ""

    property string _editId: ""
    property var _days: []
    property color _color: Theme.accent
    property string _error: ""

    signal closed()

    spacing: 8

    function load(itemObj) {
        editor._error = "";
        editor.editObj = itemObj || null;
        if (itemObj) {
            const slots = CalLogic.toList(itemObj.slots);
            const slot = slots.length > 0 ? slots[0] : {};
            editor._editId = String(itemObj.id || "");
            editor._days = CalLogic.toList(slot.days).map(Number);
            editor._color = itemObj.color || Theme.accent;
            titleInput.text = String(itemObj.title || "");
            noteInput.text = String(itemObj.note || "");
            startInput.text = String(slot.start || "");
            endInput.text = String(slot.end || "");
            fromInput.text = CalLogic.repeatItemStart(itemObj);
            untilInput.text = CalLogic.repeatItemUntil(itemObj);
        } else {
            editor._editId = "";
            editor._days = [CalLogic.parseDateKey(editor.selectedDateKey).getDay()];
            editor._color = Theme.accent;
            titleInput.text = "";
            noteInput.text = "";
            startInput.text = "";
            endInput.text = "";
            fromInput.text = editor.todayKey;
            untilInput.text = "";
        }
        IslandState.navZone = "content";
        Qt.callLater(() => titleInput.forceActiveFocus());
    }

    function toggleDay(dow) {
        const next = editor._days.slice();
        const idx = next.indexOf(dow);
        if (idx === -1) next.push(dow);
        else next.splice(idx, 1);
        editor._days = next;
        editor._error = "";
    }

    function save() {
        const title = String(titleInput.text || "").trim();
        if (!title) { editor._error = "Enter an event title"; return; }
        if (!editor._days || editor._days.length === 0) { editor._error = "Pick at least one weekday"; return; }
        const st = CalLogic.normalizeTimeToken(startInput.text);
        if (!st) { editor._error = "Invalid start time (e.g. 1300)"; return; }
        const rawEnd = String(endInput.text || "").trim();
        const en = rawEnd ? CalLogic.normalizeTimeToken(rawEnd) : "";
        if (rawEnd && !en) { editor._error = "Invalid end time (e.g. 1630)"; return; }
        if (en && CalLogic.timeSortMinutes(en) <= CalLogic.timeSortMinutes(st)) {
            editor._error = "End time must be after start time"; return;
        }
        const rawFrom = String(fromInput.text || "").trim();
        if (rawFrom && !CalLogic.isValidDateKey(rawFrom)) { editor._error = "From date: YYYY-MM-DD"; return; }
        const rawUntil = String(untilInput.text || "").trim();
        if (rawUntil && !CalLogic.isValidDateKey(rawUntil)) { editor._error = "Until date: YYYY-MM-DD"; return; }
        if (rawFrom && rawUntil && rawUntil < rawFrom) { editor._error = "Until must be after From date"; return; }

        const uniqDays = editor._days.slice().sort((a, b) => a - b);
        const orig = editor.editObj;
        const origSlots = orig ? CalLogic.toList(orig.slots) : [];
        const origMeta = orig ? CalLogic.slotMeta(orig, origSlots.length > 0 ? origSlots[0] : null) : { skip: [], archived: false };
        const keepArchived = origMeta.archived && (!rawUntil || rawUntil >= editor.todayKey);
        const item = {
            id: editor._editId || ("rep-" + Date.now() + "-" + Math.floor(Math.random() * 1000)),
            title: title,
            color: String(editor._color || Theme.accent),
            gcal: orig ? !!orig.gcal : false,
            date: null,
            start: "",
            end: "",
            note: String(noteInput.text || "").trim(),
            tag: orig ? (orig.tag || "") : "",
            slots: [{ days: uniqDays, start: st, end: en, note: CalLogic.encodeSlotMeta(rawFrom, rawUntil, origMeta.skip, keepArchived) }],
            doneDates: (orig && orig.doneDates) ? orig.doneDates : ({})
        };
        CalendarService.upsertCalendarItem(item);
        editor.closed();
    }

    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.alpha(Theme.textPrimary, 0.09) }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 30
        radius: Theme.radiusMd
        color: Theme.surfaceCard

        TextInput {
            id: titleInput
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 11
            selectByMouse: true
            clip: true
            onTextChanged: if (editor._error) editor._error = ""
            onAccepted: noteInput.forceActiveFocus()
            Keys.onEscapePressed: event => { editor.closed(); event.accepted = true; }
        }
        Text {
            visible: titleInput.text.length === 0
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 10
            text: "Class or event name"
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 11
        }
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 28
        radius: Theme.radiusMd
        color: Theme.surfaceCard

        TextInput {
            id: noteInput
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 10
            selectByMouse: true
            clip: true
            onTextChanged: if (editor._error) editor._error = ""
            onAccepted: startInput.forceActiveFocus()
            Keys.onEscapePressed: event => { editor.closed(); event.accepted = true; }
        }
        Text {
            visible: noteInput.text.length === 0
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 10
            text: "Section or note (optional)"
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 10
        }
    }

    // Weekday chips (Mon–Sun)
    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spaceXs

        Repeater {
            model: [
                { dow: 1, lbl: "M" }, { dow: 2, lbl: "T" }, { dow: 3, lbl: "W" },
                { dow: 4, lbl: "T" }, { dow: 5, lbl: "F" }, { dow: 6, lbl: "S" }, { dow: 0, lbl: "S" }
            ]

            delegate: Rectangle {
                required property var modelData
                readonly property bool active: editor._days.indexOf(modelData.dow) !== -1
                Layout.fillWidth: true
                Layout.preferredHeight: 28
                radius: 7
                color: active
                    ? Theme.alpha(Theme.accent, 0.22)
                    : (repDayM.containsMouse ? Theme.alpha(Theme.textPrimary, 0.10) : Theme.alpha(Theme.textPrimary, 0.06))
                Behavior on color { ColorAnimation { duration: 100 } }

                Text {
                    anchors.centerIn: parent
                    text: parent.modelData.lbl
                    color: parent.active ? Theme.alpha(Theme.textPrimary, 0.90) : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: parent.active ? Font.Bold : Font.Medium
                }

                MouseArea {
                    id: repDayM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: editor.toggleDay(parent.modelData.dow)
                }
            }
        }
    }

    // Start & End time
    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spaceSm

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            radius: Theme.radiusMd
            color: Theme.surfaceCard

            TextInput {
                id: startInput
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.textPrimary
                font.family: Theme.fontIcon
                font.pixelSize: 11
                selectByMouse: true
                onTextChanged: if (editor._error) editor._error = ""
                onAccepted: endInput.forceActiveFocus()
                Keys.onEscapePressed: event => { editor.closed(); event.accepted = true; }
            }
            Text {
                visible: startInput.text.length === 0
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 10
                text: "Start (1300)"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            radius: Theme.radiusMd
            color: Theme.surfaceCard

            TextInput {
                id: endInput
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.textPrimary
                font.family: Theme.fontIcon
                font.pixelSize: 11
                selectByMouse: true
                onTextChanged: if (editor._error) editor._error = ""
                onAccepted: untilInput.forceActiveFocus()
                Keys.onEscapePressed: event => { editor.closed(); event.accepted = true; }
            }
            Text {
                visible: endInput.text.length === 0
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 10
                text: "End (opt)"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
            }
        }
    }

    // From & Until dates
    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spaceSm

        Column {
            Layout.fillWidth: true
            spacing: 3
            Text { text: "From"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
            Rectangle {
                width: parent.width
                height: 28
                radius: Theme.radiusMd
                color: Theme.surfaceCard

                TextInput {
                    id: fromInput
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 9
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                    selectByMouse: true
                    onTextChanged: if (editor._error) editor._error = ""
                    Keys.onEscapePressed: event => { editor.closed(); event.accepted = true; }
                }
                Text {
                    visible: fromInput.text.length === 0
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 9
                    text: "YYYY-MM-DD"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }
        }

        Column {
            Layout.fillWidth: true
            spacing: 3
            Text { text: "Until (blank = forever)"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
            Rectangle {
                width: parent.width
                height: 28
                radius: Theme.radiusMd
                color: Theme.surfaceCard

                TextInput {
                    id: untilInput
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 9
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                    selectByMouse: true
                    onTextChanged: if (editor._error) editor._error = ""
                    onAccepted: editor.save()
                    Keys.onEscapePressed: event => { editor.closed(); event.accepted = true; }
                }
                Text {
                    visible: untilInput.text.length === 0
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 9
                    text: "YYYY-MM-DD"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }
        }
    }

    // Color swatch row
    RowLayout {
        Layout.fillWidth: true
        spacing: 0

        Repeater {
            model: Theme.calPalette

            delegate: Item {
                id: repSwatch
                required property color modelData
                readonly property bool picked: String(editor._color).toLowerCase() === String(modelData).toLowerCase()
                Layout.fillWidth: true
                Layout.preferredHeight: 26

                Rectangle {
                    anchors.centerIn: parent
                    width: repSwatch.picked ? 22 : (repSwM.containsMouse ? 20 : 18)
                    height: width
                    radius: width / 2
                    color: Theme.alpha(repSwatch.modelData, repSwatch.picked ? 0.30 : (repSwM.containsMouse ? 0.22 : 0.0))

                    Rectangle {
                        anchors.centerIn: parent
                        width: repSwatch.picked ? 14 : 12
                        height: width
                        radius: width / 2
                        color: repSwatch.modelData

                        Text {
                            visible: repSwatch.picked
                            anchors.centerIn: parent
                            text: "✓"
                            color: Theme.textOnAccent
                            font.family: Theme.fontUI
                            font.pixelSize: 8
                            font.weight: Font.Black
                        }
                    }
                }

                MouseArea {
                    id: repSwM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: editor._color = repSwatch.modelData
                }
            }
        }
    }

    Rectangle {
        visible: editor._error.length > 0
        Layout.fillWidth: true
        Layout.preferredHeight: 24
        radius: 7
        color: Theme.alpha(Theme.red, 0.16)

        Text {
            anchors.centerIn: parent
            text: editor._error
            color: Theme.red
            font.family: Theme.fontUI
            font.pixelSize: 9
            font.weight: Font.DemiBold
        }
    }

    Item { Layout.fillHeight: true }

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spaceSm

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            radius: 9
            color: repCancelM.containsMouse ? Theme.alpha(Theme.textPrimary, 0.14) : Theme.surfaceCard
            Text { anchors.centerIn: parent; text: "Cancel"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
            MouseArea { id: repCancelM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: editor.closed() }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            radius: 9
            color: repSaveM.containsMouse ? Theme.alpha(Theme.accent, 0.26) : Theme.alpha(Theme.accent, 0.17)
            Text { anchors.centerIn: parent; text: editor._editId ? "Save" : "Add"; color: Theme.alpha(Theme.textPrimary, 0.90); font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Bold }
            MouseArea { id: repSaveM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: editor.save() }
        }
    }
}
