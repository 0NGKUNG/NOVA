import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Nautilus-style 5-column Grid Clipboard Manager backed by cliphist + persistent text & image pins
Item {
    id: root

    readonly property int preferredWidth: 840
    readonly property int preferredHeight: 470

    property string query: ""
    property string filterMode: "all" // "all" | "pinned" | "images" | "text"
    property int currentIndex: 0
    property var previewItem: null

    readonly property var filteredItems: {
        const list = ClipboardService.items || [];
        const q = query.trim().toLowerCase();
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            if (!it) continue;
            if (filterMode === "pinned" && !it.pinned) continue;
            if (filterMode === "images" && !it.isImage) continue;
            if (filterMode === "text" && it.isImage) continue;
            if (q && (it.isImage || String(it.preview || "").toLowerCase().indexOf(q) === -1)) continue;
            out.push(it);
        }
        return out;
    }

    function handleEscape() {
        if (root.previewItem !== null) {
            root.previewItem = null;
            return true;
        }
        return false;
    }

    function moveSelection(delta) {
        if (filteredItems.length === 0) return;
        const next = Math.max(0, Math.min(filteredItems.length - 1, currentIndex + delta));
        currentIndex = next;
        clipGrid.positionViewAtIndex(currentIndex, GridView.Contain);
    }

    function activateIndex(idx) {
        if (idx < 0 || idx >= filteredItems.length) return;
        ClipboardService.copyItem(filteredItems[idx]);
        IslandState.close();
    }

    function focusContent(ch) {
        if (ch && ch.length > 0) {
            searchInput.text += ch;
        }
        searchInput.cursorPosition = searchInput.text.length;
        searchInput.forceActiveFocus();
    }

    function stepSubTab(delta) {
        const order = ["all", "pinned", "images", "text"];
        let idx = order.indexOf(root.filterMode);
        if (idx < 0) idx = 0;
        const nextIdx = (idx + delta + order.length) % order.length;
        root.filterMode = order[nextIdx];
        root.currentIndex = 0;
        root.previewItem = null;
    }

    function syncOnOpen() {
        ClipboardService.refresh();
        currentIndex = 0;
        previewItem = null;
        focusTimer.restart();
    }

    Timer {
        id: focusTimer
        interval: 20
        onTriggered: {
            if (IslandState.open && IslandState.activeTab === "clip" && IslandState.navZone === "content") {
                searchInput.forceActiveFocus();
            }
        }
    }

    Component.onCompleted: syncOnOpen()

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "clip") root.syncOnOpen();
        }
    }

    // 1. Pinned Top Search Box
    Rectangle {
        id: searchBox
        anchors.top: parent.top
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
            anchors.rightMargin: 10
            spacing: 8

            Text {
                text: "󰅍"
                color: searchInput.text.length > 0 ? Theme.accent : Theme.textSecondary
                font.family: Theme.fontIcon
                font.pixelSize: 13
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
                    font.pixelSize: 12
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
                        if (!root.handleEscape() && searchInput.text.length > 0) {
                            searchInput.text = "";
                        }
                    }
                    Keys.onDownPressed: event => { event.accepted = true; root.moveSelection(clipGrid.cols); }
                    Keys.onUpPressed: event => {
                        event.accepted = true;
                        if (root.currentIndex < clipGrid.cols) {
                            IslandState.navZone = "sub";
                        } else {
                            root.moveSelection(-clipGrid.cols);
                        }
                    }
                    Keys.onLeftPressed: event => {
                        if (searchInput.text.length === 0) {
                            event.accepted = true;
                            if (root.currentIndex > 0) root.moveSelection(-1);
                            else IslandState.stepMainTab(-1);
                        } else {
                            event.accepted = false;
                        }
                    }
                    Keys.onRightPressed: event => {
                        if (searchInput.text.length === 0) {
                            event.accepted = true;
                            if (root.currentIndex < root.filteredItems.length - 1) root.moveSelection(1);
                            else IslandState.stepMainTab(1);
                        } else {
                            event.accepted = false;
                        }
                    }
                    Keys.onReturnPressed: event => { event.accepted = true; root.activateIndex(root.currentIndex); }
                    Keys.onEnterPressed: event => { event.accepted = true; root.activateIndex(root.currentIndex); }
                    Keys.onPressed: event => {
                        if (event.modifiers & Qt.AltModifier) {
                            if (event.key === Qt.Key_1) { event.accepted = true; IslandState.switchTab("search"); }
                            else if (event.key === Qt.Key_2) { event.accepted = true; IslandState.switchTab("agents"); }
                            else if (event.key === Qt.Key_3) { event.accepted = true; IslandState.switchTab("chat"); }
                            else if (event.key === Qt.Key_4) { event.accepted = true; IslandState.switchTab("system"); }
                            else if (event.key === Qt.Key_5) { event.accepted = true; IslandState.switchTab("apps"); }
                            else if (event.key === Qt.Key_6) { event.accepted = true; IslandState.switchTab("focus"); }
                            else if (event.key === Qt.Key_7) { event.accepted = true; IslandState.switchTab("clip"); }
                        } else if (event.modifiers & Qt.ControlModifier) {
                            if (event.key === Qt.Key_J) { event.accepted = true; root.moveSelection(clipGrid.cols); }
                            else if (event.key === Qt.Key_K) { event.accepted = true; root.moveSelection(-clipGrid.cols); }
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    visible: searchInput.text.length === 0
                    text: "Search clipboard… (Enter to copy · Right-click image to view)"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }
            }
        }
    }

    // 2. Filter Strip (All | Pinned | Images | Text) + Status + Clear
    RowLayout {
        id: filterRow
        anchors.top: searchBox.bottom
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.rightMargin: 14
        height: 24
        spacing: 6

        Repeater {
            model: [
                { id: "all", label: "All" },
                { id: "pinned", label: "Pinned" },
                { id: "images", label: "Images" },
                { id: "text", label: "Text" }
            ]

            delegate: Rectangle {
                id: fChip
                required property var modelData
                readonly property bool active: root.filterMode === modelData.id
                readonly property bool navFocused: fChip.active && IslandState.navZone === "sub"

                implicitWidth: fLbl.implicitWidth + 14
                implicitHeight: 22
                radius: 6
                color: fChip.navFocused
                    ? "#2effffff"
                    : (fChip.active
                        ? Theme.islandPill
                        : (fMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard))
                Behavior on color { ColorAnimation { duration: 120 } }

                Rectangle {
                    visible: fChip.navFocused
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 2
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 14
                    height: 2
                    radius: 1
                    color: Theme.accent
                }

                Text {
                    id: fLbl
                    anchors.centerIn: parent
                    text: fChip.modelData.label
                    color: fChip.active ? Theme.textPrimary : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: fChip.active ? Font.DemiBold : Font.Normal
                }

                MouseArea {
                    id: fMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.filterMode = fChip.modelData.id;
                        root.currentIndex = 0;
                        root.previewItem = null;
                        IslandState.navZone = "sub";
                    }
                }
            }
        }

        Text {
            visible: ClipboardService.statusMsg.length > 0
            text: ClipboardService.statusMsg
            color: Theme.green
            font.family: Theme.fontUI
            font.pixelSize: 11
            font.weight: Font.Medium
            Layout.leftMargin: 4
        }

        Item { Layout.fillWidth: true }

        Text {
            text: root.filteredItems.length + (root.filteredItems.length === 1 ? " item" : " items")
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 11
        }

        Rectangle {
            implicitWidth: clrTxt.implicitWidth + 12
            implicitHeight: 22
            radius: 6
            color: clrMouse.containsMouse ? "#35f38ba8" : Theme.surfaceCard

            Text {
                id: clrTxt
                anchors.centerIn: parent
                text: "Clear"
                color: clrMouse.containsMouse ? Theme.red : Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
            }

            MouseArea {
                id: clrMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: ClipboardService.clearHistory()
            }
        }
    }

    // 3. Nautilus-Style 5-Column Grid (Image-only & Text-only clean cards)
    Item {
        anchors.top: filterRow.bottom
        anchors.topMargin: 8
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 12
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.right: parent.right
        anchors.rightMargin: 10
        clip: true

        GridView {
            id: clipGrid
            anchors.fill: parent
            readonly property int cols: 5
            cellWidth: Math.floor(width / cols)
            cellHeight: 132
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.filteredItems

            delegate: Item {
                id: clipCell
                required property var modelData
                required property int index
                readonly property bool selected: root.currentIndex === index
                readonly property bool hovered: cardMouse.containsMouse || actionBarHover.hovered

                width: clipGrid.cellWidth
                height: clipGrid.cellHeight

                Rectangle {
                    id: clipCard
                    anchors.fill: parent
                    anchors.margins: 4
                    radius: 10
                    clip: true
                    color: clipCell.selected
                        ? Theme.islandPill
                        : (clipCell.hovered ? Theme.glassPillHover : Theme.surfaceCard)
                    border.width: clipCell.selected ? 1 : 0
                    border.color: clipCell.selected ? "#55ffffff" : "transparent"

                    Behavior on color { ColorAnimation { duration: 100 } }

                    MouseArea {
                        id: cardMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onEntered: root.currentIndex = clipCell.index
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton && clipCell.modelData.isImage) {
                                root.previewItem = clipCell.modelData;
                            } else {
                                root.activateIndex(clipCell.index);
                            }
                        }
                    }

                    // IMAGE CARD: pure full-bleed image only (no text label)
                    Image {
                        anchors.fill: parent
                        visible: clipCell.modelData.isImage && (clipCell.modelData.thumbPath || "").length > 0
                        source: clipCell.modelData.thumbPath || ""
                        sourceSize.width: 240
                        sourceSize.height: 180
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: false
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: clipCell.modelData.isImage && (clipCell.modelData.thumbPath || "").length === 0
                        text: "󰋩"
                        color: clipCell.modelData.pinned ? Theme.yellow : Theme.textMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: 24
                    }

                    // TEXT CARD: pure clean wrapped text only (no extra chrome)
                    Text {
                        anchors.fill: parent
                        anchors.margins: 10
                        visible: !clipCell.modelData.isImage
                        text: String(clipCell.modelData.preview || "")
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        lineHeight: 1.25
                        wrapMode: Text.Wrap
                        maximumLineCount: 6
                        elide: Text.ElideRight
                        verticalAlignment: Text.AlignTop
                    }

                    // Floating top-right micro action bar (pin always shown; View/Pin/Delete on hover)
                    Rectangle {
                        id: cardActions
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 5
                        anchors.rightMargin: 5
                        visible: clipCell.modelData.pinned || clipCell.hovered
                        implicitWidth: actRow.implicitWidth + 6
                        implicitHeight: 22
                        radius: 6
                        color: "#cc11111b"

                        HoverHandler {
                            id: actionBarHover
                        }

                        Row {
                            id: actRow
                            anchors.centerIn: parent
                            spacing: 2

                            // View Image (images only, on hover)
                            Rectangle {
                                visible: clipCell.modelData.isImage && clipCell.hovered
                                width: 18
                                height: 18
                                radius: 4
                                color: viewImgMouse.containsMouse ? "#30ffffff" : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰈈"
                                    color: viewImgMouse.containsMouse ? Theme.accent : Theme.textSecondary
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    id: viewImgMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.previewItem = clipCell.modelData
                                }
                            }

                            // Pin / Unpin (both images AND text)
                            Rectangle {
                                visible: clipCell.modelData.pinned || clipCell.hovered
                                width: 18
                                height: 18
                                radius: 4
                                color: pinMouse.containsMouse ? "#35f9e2af" : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰐃"
                                    color: clipCell.modelData.pinned ? Theme.yellow : Theme.textSecondary
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    id: pinMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ClipboardService.togglePin(clipCell.modelData)
                                }
                            }

                            // Delete (on hover)
                            Rectangle {
                                visible: clipCell.hovered
                                width: 18
                                height: 18
                                radius: 4
                                color: delMouse.containsMouse ? "#35f38ba8" : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: delMouse.containsMouse ? Theme.red : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: delMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ClipboardService.deleteItem(clipCell.modelData)
                                }
                            }
                        }
                    }
                }
            }
        }

        Text {
            anchors.centerIn: parent
            visible: root.filteredItems.length === 0
            text: ClipboardService.loading
                ? "Loading clipboard…"
                : (root.filterMode === "pinned"
                    ? "No pinned items yet"
                    : (root.filterMode === "images"
                        ? "No clipboard images"
                        : (root.filterMode === "text" ? "No clipboard text" : "Clipboard history is empty")))
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 12
        }
    }

    // 4. Inline Image-Only Lightbox Preview Overlay
    Rectangle {
        id: imgLightbox
        anchors.fill: parent
        anchors.margins: 8
        radius: 13
        color: "#ea0b0b12"
        opacity: root.previewItem !== null ? 1.0 : 0.0
        visible: opacity > 0.01
        enabled: root.previewItem !== null

        Behavior on opacity {
            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.previewItem = null
        }

        Image {
            anchors.fill: parent
            anchors.topMargin: 18
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            anchors.bottomMargin: 60
            source: (root.previewItem && root.previewItem.thumbPath) ? root.previewItem.thumbPath : ""
            sourceSize.width: 1000
            sourceSize.height: 600
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            cache: false
        }

        // Floating Bottom Pill Toolbar
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 14
            anchors.horizontalCenter: parent.horizontalCenter
            implicitWidth: lbBar.implicitWidth + 16
            implicitHeight: 34
            radius: 10
            color: "#f2181825"

            MouseArea {
                anchors.fill: parent
                onClicked: mouse => mouse.accepted = true
            }

            RowLayout {
                id: lbBar
                anchors.centerIn: parent
                spacing: 8

                Rectangle {
                    implicitWidth: lbCopyTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 7
                    color: lbCopyMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill
                    Text {
                        id: lbCopyTxt
                        anchors.centerIn: parent
                        text: "Copy"
                        color: Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        id: lbCopyMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.previewItem) ClipboardService.copyItem(root.previewItem);
                            root.previewItem = null;
                            IslandState.close();
                        }
                    }
                }

                Rectangle {
                    implicitWidth: lbPinTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 7
                    color: lbPinMouse.containsMouse ? "#35f9e2af" : Theme.surfaceCard
                    Text {
                        id: lbPinTxt
                        anchors.centerIn: parent
                        text: (root.previewItem && root.previewItem.pinned) ? "Unpin" : "Pin"
                        color: (root.previewItem && root.previewItem.pinned) ? Theme.yellow : Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.Medium
                    }
                    MouseArea {
                        id: lbPinMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.previewItem) {
                                ClipboardService.togglePin(root.previewItem);
                                root.previewItem = null;
                            }
                        }
                    }
                }

                Rectangle {
                    implicitWidth: lbDelTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 7
                    color: lbDelMouse.containsMouse ? "#45f38ba8" : Theme.surfaceCard
                    Text {
                        id: lbDelTxt
                        anchors.centerIn: parent
                        text: "Delete"
                        color: lbDelMouse.containsMouse ? Theme.red : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: lbDelMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.previewItem) {
                                ClipboardService.deleteItem(root.previewItem);
                                root.previewItem = null;
                            }
                        }
                    }
                }

                Rectangle {
                    implicitWidth: lbClsTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 7
                    color: lbClsMouse.containsMouse ? Theme.glassPillHover : "transparent"
                    Text {
                        id: lbClsTxt
                        anchors.centerIn: parent
                        text: "Close"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: lbClsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.previewItem = null
                    }
                }
            }
        }
    }
}
