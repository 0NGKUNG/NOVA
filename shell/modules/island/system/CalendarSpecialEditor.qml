import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "../../../utils/CalendarLogic.js" as CalLogic

// Lazy-loaded in-place editor for yearly special dates (birthdays, anniversaries, milestones).
ColumnLayout {
    id: editor

    property var editObj: null
    property string selectedDateKey: ""

    property string _editId: ""
    property color _color: Theme.mauve
    property string _error: ""

    signal closed()

    spacing: 8

    function load(itemObj) {
        editor._error = "";
        editor.editObj = itemObj || null;
        if (itemObj) {
            editor._editId = String(itemObj.id || "");
            editor._color = itemObj.color || Theme.mauve;
            titleInput.text = String(itemObj.title || "");
            const dStr = String(itemObj.date || "");
            dateInput.text = /^\d{4}-\d{2}-\d{2}$/.test(dStr) ? (dStr.slice(8, 10) + "-" + dStr.slice(5, 7)) : "";
            yearInput.text = String(itemObj.note || "").trim();
        } else {
            editor._editId = "";
            editor._color = Theme.mauve;
            titleInput.text = "";
            const selStr = String(editor.selectedDateKey || "");
            dateInput.text = /^\d{4}-\d{2}-\d{2}$/.test(selStr) ? (selStr.slice(8, 10) + "-" + selStr.slice(5, 7)) : "";
            yearInput.text = "";
        }
        IslandState.navZone = "content";
        Qt.callLater(() => titleInput.forceActiveFocus());
    }

    function save() {
        const title = String(titleInput.text || "").trim();
        if (!title) { editor._error = "Enter a name"; return; }
        const parsed = CalLogic.parseSpecialDateInput(dateInput.text);
        if (!parsed) { editor._error = "Date: DD-MM (e.g. 08-01)"; return; }
        let yr = String(yearInput.text || "").trim();
        if (!yr && parsed.year) yr = parsed.year;
        if (yr && !/^\d{4}$/.test(yr)) { editor._error = "Year: 4 digits (optional)"; return; }
        const orig = editor.editObj;
        const item = {
            id: editor._editId || ("spec-" + Date.now() + "-" + Math.floor(Math.random() * 1000)),
            title: title,
            color: String(editor._color || Theme.mauve),
            gcal: false,
            date: "2000-" + parsed.mmdd,
            start: "",
            end: "",
            note: yr,
            tag: "special",
            slots: [],
            doneDates: orig && orig.doneDates ? orig.doneDates : ({})
        };
        CalendarService.upsertCalendarItem(item);
        editor.closed();
    }

    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.alpha(Theme.textPrimary, 0.09) }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 32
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
            onAccepted: dateInput.forceActiveFocus()
            Keys.onEscapePressed: event => { editor.closed(); event.accepted = true; }
        }
        Text {
            visible: titleInput.text.length === 0
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 10
            text: "Name (or bd | Birthday, anni | Anniversary)"
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 11
        }
    }

    Row {
        Layout.fillWidth: true
        spacing: Theme.spaceSm

        Repeater {
            model: [
                { label: "Birthday", token: "bd", kind: "birthday" },
                { label: "Anniversary", token: "anni", kind: "anniversary" },
                { label: "Dot", token: "", kind: "" }
            ]
            delegate: Rectangle {
                id: iconChip
                required property var modelData
                readonly property string currentKind: CalLogic.specialIconKind(CalLogic.parseSpecialTitle(titleInput.text).emote)
                readonly property string currentEmote: CalLogic.parseSpecialTitle(titleInput.text).emote
                readonly property bool isActive: modelData.kind.length > 0
                    ? currentKind === modelData.kind
                    : (currentEmote.length === 0)
                implicitWidth: chipRow.implicitWidth + 16
                height: 24
                radius: Theme.radiusMd
                color: isActive
                    ? Theme.alpha(editor._color, 0.22)
                    : (chipMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.12) : Theme.surfaceCard)
                border.width: 0
                Behavior on color { ColorAnimation { duration: 110 } }

                RowLayout {
                    id: chipRow
                    anchors.centerIn: parent
                    spacing: 5

                    SpecialEventIcon {
                        visible: iconChip.modelData.kind.length > 0
                        Layout.alignment: Qt.AlignVCenter
                        size: 13
                        emote: iconChip.modelData.token
                        tintColor: editor._color
                    }

                    Rectangle {
                        visible: iconChip.modelData.kind.length === 0
                        Layout.alignment: Qt.AlignVCenter
                        width: 6
                        height: 6
                        radius: 3
                        color: editor._color
                    }

                    Text {
                        Layout.alignment: Qt.AlignVCenter
                        text: iconChip.modelData.label
                        color: iconChip.isActive ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: iconChip.isActive ? Font.DemiBold : Font.Normal
                    }
                }

                MouseArea {
                    id: chipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        titleInput.text = CalLogic.applySpecialEmote(titleInput.text, iconChip.modelData.token);
                        titleInput.forceActiveFocus();
                    }
                }
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spaceSm

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 3
            Text { text: "Date (DD-MM)"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                radius: Theme.radiusMd
                color: Theme.surfaceCard

                TextInput {
                    id: dateInput
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    selectByMouse: true
                    onTextChanged: if (editor._error) editor._error = ""
                    onAccepted: yearInput.forceActiveFocus()
                    Keys.onEscapePressed: event => { editor.closed(); event.accepted = true; }
                }
                Text {
                    visible: dateInput.text.length === 0
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    text: "08-01"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 3
            Text { text: "Year (optional)"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                radius: Theme.radiusMd
                color: Theme.surfaceCard

                TextInput {
                    id: yearInput
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    selectByMouse: true
                    onTextChanged: if (editor._error) editor._error = ""
                    onAccepted: editor.save()
                    Keys.onEscapePressed: event => { editor.closed(); event.accepted = true; }
                }
                Text {
                    visible: yearInput.text.length === 0
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    text: "e.g. 2005"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
            }
        }
    }

    Row {
        Layout.fillWidth: true
        spacing: Theme.spaceSm

        Repeater {
            model: Theme.calPalette
            delegate: Item {
                id: specSwatch
                required property color modelData
                readonly property bool picked: String(editor._color).toLowerCase() === String(modelData).toLowerCase()
                width: 20
                height: 20

                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    color: "transparent"
                    border.width: 2
                    border.color: Theme.textPrimary
                    visible: specSwatch.picked
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: specSwatch.picked ? 12 : 16
                    height: specSwatch.picked ? 12 : 16
                    radius: width / 2
                    color: specSwatch.modelData
                    Behavior on width { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                    Behavior on height { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: editor._color = specSwatch.modelData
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
            color: specCancelM.containsMouse ? Theme.alpha(Theme.textPrimary, 0.14) : Theme.surfaceCard
            Text { anchors.centerIn: parent; text: "Cancel"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
            MouseArea { id: specCancelM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: editor.closed() }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            radius: 9
            color: specSaveM.containsMouse ? Theme.alpha(Theme.mauve, 0.26) : Theme.alpha(Theme.mauve, 0.17)
            Text { anchors.centerIn: parent; text: editor._editId ? "Save" : "Add"; color: Theme.alpha(Theme.textPrimary, 0.90); font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Bold }
            MouseArea { id: specSaveM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: editor.save() }
        }
    }
}
