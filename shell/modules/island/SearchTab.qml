import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import "../../config"
import "../../services"

// Spotlight-style keyboard-first Search tab inside the Morphing NOVA Island
Item {
    id: root

    property string query: ""
    property int currentIndex: 0
    readonly property var results: SearchService.queryResults(query)

    readonly property int listHeight: results.length > 0 ? Math.min(296, results.length * 48 - 4) : 44
    readonly property int preferredWidth: 620
    readonly property int preferredHeight: Math.max(150, Math.min(410, 8 + 40 + 10 + listHeight + 10 + 22 + 12))

    function focusContent(ch) {
        if (ch && ch.length > 0) {
            searchInput.text += ch;
        }
        searchInput.cursorPosition = searchInput.text.length;
        searchInput.forceActiveFocus();
    }

    function syncFromState() {
        searchInput.text = IslandState.initialQuery;
        query = searchInput.text;
        searchInput.cursorPosition = searchInput.text.length;
        currentIndex = 0;
        resultsList.positionViewAtBeginning();
        focusTimer.restart();
    }

    function moveSelection(delta) {
        if (results.length === 0) return;
        currentIndex = (currentIndex + delta + results.length) % results.length;
        resultsList.positionViewAtIndex(currentIndex, ListView.Contain);
    }

    function activateIndex(idx) {
        if (idx < 0 || idx >= results.length) return;
        const item = results[idx];
        IslandState.close();
        SearchService.executeItem(item);
    }

    function setPrefix(prefix) {
        searchInput.text = prefix;
        query = prefix;
        searchInput.cursorPosition = searchInput.text.length;
        currentIndex = 0;
        searchInput.forceActiveFocus();
    }

    Component.onCompleted: syncFromState()

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            root.syncFromState();
        }
    }

    Timer {
        id: focusTimer
        interval: 16
        onTriggered: {
            if (IslandState.open && IslandState.activeTab === "search" && IslandState.navZone === "content") {
                searchInput.forceActiveFocus();
            }
        }
    }

    // Pinned search input box (locked at y = 8 — never moves vertically)
    Rectangle {
        id: searchBox
        anchors.top: parent.top
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.rightMargin: 14
        height: 40
        radius: 11
        color: Theme.surfaceCard

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 10
                spacing: 10

                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: ""
                    color: searchInput.text.length > 0 ? Theme.accent : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 14
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    TextInput {
                        id: searchInput
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        color: Theme.textPrimary
                        selectionColor: "#5589b4fa"
                        selectedTextColor: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 14
                        clip: true

                        onActiveFocusChanged: {
                            if (activeFocus) IslandState.navZone = "content";
                        }

                        onTextChanged: {
                            root.query = text;
                            root.currentIndex = 0;
                        }

                        Keys.onEscapePressed: event => {
                            event.accepted = true;
                            if (searchInput.text.length > 0) searchInput.text = "";
                        }
                        Keys.onDownPressed: event => {
                            event.accepted = true;
                            root.moveSelection(1);
                        }
                        Keys.onUpPressed: event => {
                            event.accepted = true;
                            if (root.currentIndex <= 0) {
                                IslandState.navZone = "main";
                            } else {
                                root.moveSelection(-1);
                            }
                        }
                        Keys.onLeftPressed: event => {
                            if (searchInput.text.length === 0) {
                                event.accepted = true;
                                IslandState.stepMainTab(-1);
                            } else {
                                event.accepted = false;
                            }
                        }
                        Keys.onRightPressed: event => {
                            if (searchInput.text.length === 0) {
                                event.accepted = true;
                                IslandState.stepMainTab(1);
                            } else {
                                event.accepted = false;
                            }
                        }
                        Keys.onTabPressed: event => {
                            event.accepted = true;
                            root.moveSelection(1);
                        }
                        Keys.onBacktabPressed: event => {
                            event.accepted = true;
                            root.moveSelection(-1);
                        }
                        Keys.onReturnPressed: event => {
                            event.accepted = true;
                            root.activateIndex(root.currentIndex);
                        }
                        Keys.onEnterPressed: event => {
                            event.accepted = true;
                            root.activateIndex(root.currentIndex);
                        }
                        Keys.onPressed: event => {
                            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_J) {
                                event.accepted = true;
                                root.moveSelection(1);
                            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_K) {
                                event.accepted = true;
                                root.moveSelection(-1);
                            } else if (event.modifiers & Qt.AltModifier) {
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
                        visible: searchInput.text.length === 0
                        text: "Search apps…  (@ windows · = calc · > cmd)"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        elide: Text.ElideRight
                    }
                }

                // Clear button when query is non-empty
                Rectangle {
                    visible: searchInput.text.length > 0
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: 22
                    implicitHeight: 22
                    radius: 6
                    color: clearMouse.containsMouse ? Theme.glassPillHover : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰅖"
                        color: Theme.textSecondary
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: clearMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.setPrefix("")
                    }
                }
            }
        }

        // Scrollable results list (fills between pinned search box and footer)
        Item {
            id: resultsContainer
            anchors.top: searchBox.bottom
            anchors.topMargin: 10
            anchors.bottom: footerRow.top
            anchors.bottomMargin: 10
            anchors.left: parent.left
            anchors.leftMargin: 14
            anchors.right: parent.right
            anchors.rightMargin: 14
            clip: true

            ListView {
                id: resultsList
                anchors.fill: parent
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: root.results

                delegate: Rectangle {
                    id: rowItem
                    required property var modelData
                    required property int index

                    readonly property bool isSelected: root.currentIndex === index
                    readonly property string resolvedIcon: modelData.icon ? Quickshell.iconPath(modelData.icon, true) : ""

                    width: resultsList.width
                    height: 44
                    radius: 10
                    color: isSelected ? Theme.islandPill : (rowMouse.containsMouse ? Theme.glassPillHover : "transparent")

                    Behavior on color {
                        ColorAnimation { duration: 120 }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 12
                        spacing: 10

                        // Left icon or Nerd Font fallback badge
                        Item {
                            Layout.alignment: Qt.AlignVCenter
                            width: 26
                            height: 26

                            IconImage {
                                anchors.centerIn: parent
                                width: 22
                                height: 22
                                visible: rowItem.resolvedIcon.length > 0
                                source: rowItem.resolvedIcon
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: 7
                                visible: rowItem.resolvedIcon.length === 0
                                color: Theme.surfaceCard

                                Text {
                                    anchors.centerIn: parent
                                    text: rowItem.modelData.glyph || "󰣆"
                                    color: Theme.accent
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 13
                                }
                            }
                        }

                        // Title & subtitle
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 1

                            Text {
                                Layout.fillWidth: true
                                text: rowItem.modelData.title || ""
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 13
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: (rowItem.modelData.subtitle || "").length > 0
                                text: rowItem.modelData.subtitle || ""
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }

                        // Optional right badge + enter hint
                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            visible: (rowItem.modelData.badge || "").length > 0
                            text: rowItem.modelData.badge || ""
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }

                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            visible: rowItem.isSelected
                            text: "↵"
                            color: Theme.accent
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }

                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: root.currentIndex = rowItem.index
                        onClicked: root.activateIndex(rowItem.index)
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: root.results.length === 0
                text: "No matches found"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }
        }

        // Micro-footer: quick prefix mode chips & result count (pinned to bottom)
        RowLayout {
            id: footerRow
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 14
            anchors.left: parent.left
            anchors.leftMargin: 14
            anchors.right: parent.right
            anchors.rightMargin: 14
            height: 22
            spacing: 6

            Repeater {
                model: [
                    { label: "Apps", prefix: "" },
                    { label: "@ Windows", prefix: "@" },
                    { label: "= Calc", prefix: "=" },
                    { label: "> Cmd", prefix: ">" }
                ]

                delegate: Rectangle {
                    id: modeChip
                    required property var modelData
                    readonly property bool isModeActive: {
                        const q = root.query.trim();
                        if (modelData.prefix === "") return !q.startsWith("@") && !q.startsWith("=") && !q.startsWith(">");
                        return q.startsWith(modelData.prefix);
                    }

                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: chipTxt.implicitWidth + 12
                    implicitHeight: 20
                    radius: 6
                    color: isModeActive ? Theme.islandPill : (chipMouse.containsMouse ? Theme.glassPillHover : "transparent")

                    Behavior on color {
                        ColorAnimation { duration: 120 }
                    }

                    Text {
                        id: chipTxt
                        anchors.centerIn: parent
                        text: modeChip.modelData.label
                        color: modeChip.isModeActive ? Theme.textPrimary : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: modeChip.isModeActive ? Font.Medium : Font.Normal
                    }

                    MouseArea {
                        id: chipMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.setPrefix(modeChip.modelData.prefix)
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: root.results.length + (root.results.length === 1 ? " result" : " results")
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 11
            }
        }
}
