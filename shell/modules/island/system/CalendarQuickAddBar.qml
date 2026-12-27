import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Inline quick-add / edit bar with fade-only error hint and frosted Theme.calPalette picker.
Rectangle {
    id: bar

    property bool isEditing: false
    property string placeholder: "Add: 1300 1630 lecture"
    property string inputError: ""
    property color pickedColor: Theme.accent
    property bool colorPickerOpen: false
    readonly property bool inputFocused: quickAddInput.activeFocus
    readonly property bool hasError: bar.inputError.length > 0

    signal textEdited()
    signal submitted(string text)
    signal cancelRequested()
    signal colorPicked(color col)
    signal cycleColor(int delta)
    signal toggleColorPicker()

    function setInputText(txt, focusAndSelect) {
        quickAddInput.text = String(txt || "");
        if (focusAndSelect) {
            Qt.callLater(() => {
                quickAddInput.forceActiveFocus();
                quickAddInput.selectAll();
            });
        }
    }

    function clearAndBlur() {
        quickAddInput.text = "";
        quickAddInput.focus = false;
    }

    Layout.fillWidth: true
    Layout.minimumHeight: 32
    Layout.preferredHeight: 32
    Layout.maximumHeight: 32
    radius: 9
    color: bar.hasError
        ? Theme.alpha(Theme.red, 0.16)
        : (bar.isEditing
            ? Theme.alpha(Theme.accent, 0.13)
            : (quickAddInput.activeFocus ? Theme.alpha(Theme.textPrimary, 0.10) : Theme.alpha(Theme.textPrimary, 0.07)))
    border.width: 0
    Behavior on color { ColorAnimation { duration: 120 } }

    // Borderless fade-only error hint directly above the bar
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.top
        anchors.bottomMargin: 6
        height: 24
        radius: Theme.radiusMd
        color: Theme.surfaceOverlay
        opacity: (bar.hasError && !bar.colorPickerOpen) ? 1.0 : 0.0
        visible: opacity > 0.01
        z: 18
        Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

        Text {
            anchors.centerIn: parent
            text: bar.inputError
            color: Theme.red
            font.family: Theme.fontUI
            font.pixelSize: 9
            font.weight: Font.DemiBold
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 9
        anchors.rightMargin: 8
        spacing: 6

        Item {
            Layout.minimumWidth: 14
            Layout.preferredWidth: 14
            Layout.maximumWidth: 14
            Layout.fillHeight: true

            Text {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: bar.isEditing ? 0 : -1
                text: bar.isEditing ? "󰏫" : "+"
                color: bar.hasError
                    ? Theme.red
                    : ((quickAddInput.activeFocus || bar.isEditing) ? Theme.accent : Theme.textMuted)
                Behavior on color { ColorAnimation { duration: 120 } }
                font.family: bar.isEditing ? Theme.fontIcon : Theme.fontUI
                font.pixelSize: bar.isEditing ? 11 : 14
                font.weight: Font.Medium
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            TextInput {
                id: quickAddInput
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: 20
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 11
                selectByMouse: true
                clip: true
                onTextChanged: bar.textEdited()
                onActiveFocusChanged: {
                    if (activeFocus) IslandState.navZone = "content";
                }
                onAccepted: {
                    const txt = text.trim();
                    if (txt.length === 0) {
                        if (bar.isEditing) bar.cancelRequested();
                        return;
                    }
                    bar.submitted(txt);
                }
                Keys.onEscapePressed: event => {
                    bar.cancelRequested();
                    quickAddInput.text = "";
                    quickAddInput.focus = false;
                    event.accepted = true;
                }
            }

            Text {
                visible: quickAddInput.text.length === 0
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: bar.isEditing ? "Edit event…" : bar.placeholder
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 11
            }
        }

        Rectangle {
            visible: bar.isEditing
            width: 18
            height: 18
            radius: 5
            color: Theme.alpha(Theme.textPrimary, 0.16)

            Text {
                anchors.centerIn: parent
                text: "×"
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 12
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: bar.cancelRequested()
            }
        }

        Rectangle {
            Layout.minimumWidth: 20
            Layout.preferredWidth: 20
            Layout.maximumWidth: 20
            Layout.minimumHeight: 20
            Layout.preferredHeight: 20
            Layout.maximumHeight: 20
            radius: 10
            color: (bar.colorPickerOpen || calColorDotMouse.containsMouse)
                ? Theme.alpha(bar.hasError ? Theme.red : bar.pickedColor, 0.28)
                : "transparent"
            Behavior on color { ColorAnimation { duration: 120 } }

            Rectangle {
                anchors.centerIn: parent
                width: 11
                height: 11
                radius: 5.5
                color: bar.hasError ? Theme.red : bar.pickedColor
                Behavior on color { ColorAnimation { duration: 120 } }
            }

            MouseArea {
                id: calColorDotMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: mouse => {
                    if (mouse.button === Qt.RightButton) bar.cycleColor(1);
                    else bar.toggleColorPicker();
                }
                onWheel: wheel => bar.cycleColor(wheel.angleDelta.y > 0 ? -1 : 1)
            }
        }
    }

    // Full-width frosted color selector bar above quick-add
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.top
        anchors.bottomMargin: 6
        height: 34
        radius: Theme.radiusLg
        color: Theme.surfaceOverlay
        opacity: bar.colorPickerOpen ? 1.0 : 0.0
        visible: opacity > 0.01
        enabled: bar.colorPickerOpen
        z: 20
        Behavior on opacity { NumberAnimation { duration: bar.colorPickerOpen ? 140 : 100; easing.type: Easing.OutCubic } }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            spacing: 0

            Repeater {
                model: Theme.calPalette

                delegate: Item {
                    id: swatchWrap
                    required property color modelData
                    readonly property bool isChosen: String(bar.pickedColor).toLowerCase() === String(modelData).toLowerCase()

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true

                    Rectangle {
                        anchors.centerIn: parent
                        width: 26
                        height: 26
                        radius: 13
                        color: Theme.alpha(swatchWrap.modelData, swatchWrap.isChosen ? 0.28 : (swatchMouse.containsMouse ? 0.18 : 0.0))
                        Behavior on color { ColorAnimation { duration: 110 } }
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        radius: 10
                        color: swatchWrap.modelData
                        scale: swatchMouse.pressed ? 0.92 : (swatchMouse.containsMouse ? 1.08 : 1.0)
                        Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

                        Text {
                            visible: swatchWrap.isChosen
                            anchors.centerIn: parent
                            text: "✓"
                            color: Theme.textOnAccent
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Bold
                        }
                    }

                    MouseArea {
                        id: swatchMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bar.colorPicked(swatchWrap.modelData)
                    }
                }
            }
        }
    }
}
