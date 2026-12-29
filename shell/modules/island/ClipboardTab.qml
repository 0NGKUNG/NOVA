import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Nautilus-style 5-column Grid Clipboard Manager backed by native Wayland clipboard & persistent pins.
// Includes clamped currentIndex, 2-click Clear confirmation, cached thumbnails, and lightbox keys.
Item {
    id: root

    readonly property int itemCount: root.filteredItems.length
    readonly property int gridCols: root.previewItem !== null ? 5 : Math.max(3, Math.min(5, root.itemCount))
    readonly property int rowCount: root.itemCount > 0 ? Math.ceil(root.itemCount / root.gridCols) : 0
    readonly property int gridHeight: root.previewItem !== null
        ? 374
        : (root.rowCount === 0 ? 72 : Math.min(374, root.rowCount * 132))
    readonly property int preferredWidth: root.previewItem !== null
        ? 840
        : (root.gridCols * 164 + 20)
    readonly property int preferredHeight: 96 + root.gridHeight

    property string query: ""
    property string filterMode: "all" // "all" | "pinned" | "images" | "text"
    property int currentIndex: 0
    property var previewItem: null
    property bool clearArmed: false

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

    onFilteredItemsChanged: {
        if (filteredItems.length === 0) currentIndex = 0;
        else if (currentIndex >= filteredItems.length) currentIndex = filteredItems.length - 1;
    }

    onPreviewItemChanged: {
        if (previewItem !== null) {
            Qt.callLater(() => lightboxKeyHost.forceActiveFocus());
        } else if (IslandState.open && IslandState.activeTab === "clip" && IslandState.navZone === "content") {
            Qt.callLater(() => searchInput.forceActiveFocus());
        }
    }

    Timer {
        id: clearArmTimer
        interval: 3000
        repeat: false
        onTriggered: root.clearArmed = false
    }

    function cyclePreview(delta) {
        if (!root.previewItem) return;
        const imgs = root.filteredItems.filter(it => it && it.isImage);
        if (imgs.length <= 1) return;
        let idx = -1;
        for (let i = 0; i < imgs.length; i++) {
            if (imgs[i].id === root.previewItem.id) { idx = i; break; }
        }
        const nextIdx = (idx + delta + imgs.length) % imgs.length;
        root.previewItem = imgs[nextIdx];
    }

    function handleEscape() {
        if (root.previewItem !== null) {
            root.previewItem = null;
            return true;
        }
        if (root.clearArmed) {
            root.clearArmed = false;
            clearArmTimer.stop();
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
        if (ch && ch.length > 0) searchInput.text += ch;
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
        clearArmed = false;
        clearArmTimer.stop();
        focusTimer.restart();
    }

    Timer {
        id: focusTimer
        interval: 20
        onTriggered: {
            if (IslandState.open && IslandState.activeTab === "clip" && IslandState.navZone === "content" && root.previewItem === null) {
                searchInput.forceActiveFocus();
            }
        }
    }

    function applyExternalFilter() {
        const f = String(IslandState.clipFilterTarget || "all");
        if (f === "all" || f === "pinned" || f === "images" || f === "text") {
            root.filterMode = f;
        }
        root.query = String(IslandState.clipQueryTarget || "");
    }

    Component.onCompleted: {
        if (IslandState.open && IslandState.activeTab === "clip") syncOnOpen();
        if (IslandState.clipCommandSerial > 0) root.applyExternalFilter();
    }

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "clip") root.syncOnOpen();
        }
        function onClipCommandSerialChanged() {
            root.applyExternalFilter();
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
        radius: Theme.radiusLg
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
                    selectionColor: Theme.selectionBg
                    selectedTextColor: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    clip: true

                    onActiveFocusChanged: { if (activeFocus) IslandState.navZone = "content"; }

                    onTextChanged: {
                        root.query = text;
                        root.currentIndex = 0;
                    }

                    Keys.onEscapePressed: event => {
                        event.accepted = true;
                        if (!root.handleEscape() && searchInput.text.length > 0) searchInput.text = "";
                    }
                    Keys.onDownPressed: event => { event.accepted = true; root.moveSelection(clipGrid.cols); }
                    Keys.onUpPressed: event => {
                        event.accepted = true;
                        if (root.currentIndex < clipGrid.cols) IslandState.navZone = "sub";
                        else root.moveSelection(-clipGrid.cols);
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
                        if (event.modifiers & Qt.ControlModifier) {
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

    // 2. Filter Strip + 2-click Clear
    RowLayout {
        id: filterRow
        anchors.top: searchBox.bottom
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.rightMargin: 14
        height: 24
        spacing: Theme.spaceSm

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
                radius: Theme.radiusSm
                color: fChip.navFocused
                    ? Theme.alpha(Theme.textPrimary, 0.18)
                    : (fChip.active ? Theme.islandPill : (fMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard))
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
            radius: Theme.radiusSm
            color: root.clearArmed
                ? Theme.alpha(Theme.red, 0.34)
                : (clrMouse.containsMouse ? Theme.alpha(Theme.red, 0.21) : Theme.surfaceCard)
            Behavior on color { ColorAnimation { duration: 110 } }

            Text {
                id: clrTxt
                anchors.centerIn: parent
                text: root.clearArmed ? "Clear all?" : "Clear"
                color: (root.clearArmed || clrMouse.containsMouse) ? Theme.red : Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: root.clearArmed ? Font.Bold : Font.Normal
            }

            MouseArea {
                id: clrMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (root.clearArmed) {
                        clearArmTimer.stop();
                        root.clearArmed = false;
                        ClipboardService.clearHistory();
                    } else {
                        root.clearArmed = true;
                        clearArmTimer.restart();
                    }
                }
            }
        }
    }

    // 3. Nautilus-Style 5-Column Grid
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
            readonly property int cols: root.gridCols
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
                    radius: Theme.radiusLg
                    clip: true
                    color: clipCell.selected
                        ? Theme.accentTint
                        : (clipCell.hovered ? Theme.glassPillHover : Theme.surfaceCard)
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

                    // Cached thumbnail (each clip item has a unique thumbPath)
                    Image {
                        anchors.fill: parent
                        visible: clipCell.modelData.isImage && (clipCell.modelData.thumbPath || "").length > 0
                        source: clipCell.modelData.thumbPath || ""
                        sourceSize.width: 240
                        sourceSize.height: 180
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: clipCell.modelData.isImage && (clipCell.modelData.thumbPath || "").length === 0
                        text: "󰋩"
                        color: clipCell.modelData.pinned ? Theme.yellow : Theme.textMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: 24
                    }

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

                    Rectangle {
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 5
                        anchors.rightMargin: 5
                        visible: clipCell.modelData.pinned || clipCell.hovered
                        implicitWidth: actRow.implicitWidth + 6
                        implicitHeight: 22
                        radius: Theme.radiusSm
                        color: Theme.surfaceScrim

                        HoverHandler { id: actionBarHover }

                        Row {
                            id: actRow
                            anchors.centerIn: parent
                            spacing: 2

                            Rectangle {
                                visible: clipCell.modelData.isImage && clipCell.hovered
                                width: 18
                                height: 18
                                radius: Theme.radiusXs
                                color: viewImgMouse.containsMouse ? Theme.alpha(Theme.textPrimary, 0.19) : "transparent"
                                Text { anchors.centerIn: parent; text: "󰈈"; color: viewImgMouse.containsMouse ? Theme.accent : Theme.textSecondary; font.family: Theme.fontIcon; font.pixelSize: 11 }
                                MouseArea { id: viewImgMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.previewItem = clipCell.modelData }
                            }

                            Rectangle {
                                visible: clipCell.modelData.pinned || clipCell.hovered
                                width: 18
                                height: 18
                                radius: Theme.radiusXs
                                color: pinMouse.containsMouse ? Theme.alpha(Theme.yellow, 0.21) : "transparent"
                                Text { anchors.centerIn: parent; text: "󰐃"; color: clipCell.modelData.pinned ? Theme.yellow : Theme.textSecondary; font.family: Theme.fontIcon; font.pixelSize: 11 }
                                MouseArea { id: pinMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ClipboardService.togglePin(clipCell.modelData) }
                            }

                            Rectangle {
                                visible: clipCell.hovered
                                width: 18
                                height: 18
                                radius: Theme.radiusXs
                                color: delMouse.containsMouse ? Theme.alpha(Theme.red, 0.21) : "transparent"
                                Text { anchors.centerIn: parent; text: "×"; color: delMouse.containsMouse ? Theme.red : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 12 }
                                MouseArea { id: delMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ClipboardService.deleteItem(clipCell.modelData) }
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

    // 4. Inline Image-Only Lightbox Preview Overlay with keyboard shortcuts
    Rectangle {
        id: imgLightbox
        anchors.fill: parent
        anchors.margins: 8
        radius: 13
        color: Theme.surfaceOverlay
        opacity: root.previewItem !== null ? 1.0 : 0.0
        visible: opacity > 0.01
        enabled: root.previewItem !== null
        Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

        Item {
            id: lightboxKeyHost
            focus: root.previewItem !== null
            Keys.onPressed: event => {
                if (!root.previewItem) return;
                if (event.key === Qt.Key_Escape) {
                    event.accepted = true;
                    root.previewItem = null;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    event.accepted = true;
                    ClipboardService.copyItem(root.previewItem);
                    root.previewItem = null;
                    IslandState.close();
                } else if (event.key === Qt.Key_P) {
                    event.accepted = true;
                    ClipboardService.togglePin(root.previewItem);
                    root.previewItem = null;
                } else if (event.key === Qt.Key_Delete) {
                    event.accepted = true;
                    ClipboardService.deleteItem(root.previewItem);
                    root.previewItem = null;
                } else if (event.key === Qt.Key_Left) {
                    event.accepted = true;
                    root.cyclePreview(-1);
                } else if (event.key === Qt.Key_Right) {
                    event.accepted = true;
                    root.cyclePreview(1);
                }
            }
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
            cache: true
        }

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 14
            anchors.horizontalCenter: parent.horizontalCenter
            implicitWidth: lbBar.implicitWidth + 16
            implicitHeight: 34
            radius: Theme.radiusLg
            color: Theme.glassPanel

            MouseArea { anchors.fill: parent; onClicked: mouse => mouse.accepted = true }

            RowLayout {
                id: lbBar
                anchors.centerIn: parent
                spacing: 8

                Rectangle {
                    implicitWidth: lbCopyTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 7
                    color: lbCopyMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill
                    Text { id: lbCopyTxt; anchors.centerIn: parent; text: "Copy"; color: Theme.accent; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.DemiBold }
                    MouseArea {
                        id: lbCopyMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: { if (root.previewItem) ClipboardService.copyItem(root.previewItem); root.previewItem = null; IslandState.close(); }
                    }
                }

                Rectangle {
                    implicitWidth: lbPinTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 7
                    color: lbPinMouse.containsMouse ? Theme.alpha(Theme.yellow, 0.21) : Theme.surfaceCard
                    Text {
                        id: lbPinTxt; anchors.centerIn: parent
                        text: (root.previewItem && root.previewItem.pinned) ? "Unpin" : "Pin"
                        color: (root.previewItem && root.previewItem.pinned) ? Theme.yellow : Theme.textPrimary
                        font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium
                    }
                    MouseArea {
                        id: lbPinMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: { if (root.previewItem) { ClipboardService.togglePin(root.previewItem); root.previewItem = null; } }
                    }
                }

                Rectangle {
                    implicitWidth: lbDelTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 7
                    color: lbDelMouse.containsMouse ? Theme.alpha(Theme.red, 0.27) : Theme.surfaceCard
                    Text { id: lbDelTxt; anchors.centerIn: parent; text: "Delete"; color: lbDelMouse.containsMouse ? Theme.red : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 11 }
                    MouseArea {
                        id: lbDelMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: { if (root.previewItem) { ClipboardService.deleteItem(root.previewItem); root.previewItem = null; } }
                    }
                }

                Rectangle {
                    implicitWidth: lbClsTxt.implicitWidth + 16
                    implicitHeight: 24
                    radius: 7
                    color: lbClsMouse.containsMouse ? Theme.glassPillHover : "transparent"
                    Text { id: lbClsTxt; anchors.centerIn: parent; text: "Close"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 11 }
                    MouseArea { id: lbClsMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.previewItem = null }
                }
            }
        }
    }
}
