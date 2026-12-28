import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Split-pane Processes View coordinating TaskSystemInfoPane, search bar above the table,
// sortable header bar, virtualized ListView (TaskProcessRow), and TaskProcessContextMenu.
Item {
    id: view

    required property var tm
    required property var unifiedModel

    readonly property int infoPaneWidth: Math.max(180, Math.round((mainSplit.width - 32) / 5))
    readonly property int colPidW: 48
    readonly property int colCpuW: 54
    readonly property int colRamW: 68
    readonly property int colDiskW: 68
    readonly property int colNetW: 68
    readonly property int colGpuW: 54

    function sortCaret(key) {
        if (view.tm.sortBy !== key) return "";
        return view.tm.sortAsc ? " ▲" : " ▼";
    }

    function focusSearch(ch) {
        if (ch && ch.length > 0) filterInput.text += ch;
        filterInput.cursorPosition = filterInput.text.length;
        filterInput.forceActiveFocus();
    }

    function setSearchText(txt) {
        filterInput.text = String(txt || "");
        view.tm.filterText = filterInput.text;
    }

    function clearSearch() {
        if (filterInput.text.length > 0) {
            filterInput.text = "";
            view.tm.filterText = "";
            return true;
        }
        return false;
    }

    function closeContextMenu() {
        return ctxMenu.close();
    }

    function _findRowIndex(rKey) {
        const key = String(rKey || "");
        if (!key || !view.unifiedModel) return -1;
        for (let i = 0; i < view.unifiedModel.count; i++) {
            const row = view.unifiedModel.get(i);
            if (row && String(row.rowKey || "") === key) return i;
        }
        return -1;
    }

    function scrollToRowKey(rKey) {
        const idx = view._findRowIndex(rKey);
        if (idx >= 0) list.positionViewAtIndex(idx, ListView.Contain);
        return idx;
    }

    function openContextMenuForRowKey(rKey) {
        const idx = view.scrollToRowKey(rKey);
        if (idx < 0) return false;
        const row = view.unifiedModel.get(idx);
        if (!row) return false;
        const rowLabel = String(row.title || row.comm || ("PID " + row.pid));
        const anchorPt = list.mapToItem(view, Math.min(260, Math.max(80, list.width * 0.42)), Math.min(list.height - 80, Math.max(24, (idx * 32) - list.contentY + 24)));
        ctxMenu.openForRow(
            anchorPt.x,
            anchorPt.y,
            String(row.rowKey || ""),
            Number(row.pid || 0),
            rowLabel,
            String(row.winAddr || ""),
            String(row.state || "S"),
            Boolean(row.isTray)
        );
        return true;
    }

    RowLayout {
        id: mainSplit
        anchors.fill: parent
        spacing: 8

        TaskSystemInfoPane {
            visible: view.tm.selectedRowKey.length === 0
            Layout.preferredWidth: view.infoPaneWidth
            Layout.minimumWidth: view.infoPaneWidth
            Layout.maximumWidth: view.infoPaneWidth
            Layout.fillHeight: true
            tm: view.tm
        }

        TaskProcessInspector {
            visible: view.tm.selectedRowKey.length > 0
            Layout.preferredWidth: view.infoPaneWidth
            Layout.minimumWidth: view.infoPaneWidth
            Layout.maximumWidth: view.infoPaneWidth
            Layout.fillHeight: true
            tm: view.tm
        }

        // Right: Search Bar + Grouped Process Table
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 8

            // Slim Search Bar scoped solely above the Task section (+ Pause/Resume)
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                Layout.minimumHeight: 28
                Layout.preferredHeight: 28
                Layout.maximumHeight: 28
                spacing: 6

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 28
                    radius: 8
                    color: Theme.surfaceCard

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 6

                        Text {
                            text: ""
                            color: filterInput.text.length > 0 ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontIcon
                            font.pixelSize: 10
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            TextInput {
                                id: filterInput
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.right: parent.right
                                color: Theme.textPrimary
                                selectionColor: Theme.selectionBg
                                selectedTextColor: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                clip: true
                                onTextChanged: view.tm.filterText = text
                                onActiveFocusChanged: if (activeFocus) IslandState.navZone = "content"
                            }
                            Text {
                                visible: filterInput.text.length === 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Search process name or PID…"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                        }

                        Text {
                            visible: filterInput.text.length > 0
                            text: "×"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                cursorShape: Qt.PointingHandCursor
                                onClicked: { filterInput.text = ""; view.tm.filterText = ""; }
                            }
                        }
                    }
                }

                // Pause/Resume button
                Rectangle {
                    width: 28
                    height: 28
                    radius: 7
                    color: view.tm.paused ? Theme.alpha(Theme.yellow, 0.22) : (pauseMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard)
                    Text {
                        anchors.centerIn: parent
                        text: view.tm.paused ? "▶" : "⏸"
                        color: view.tm.paused ? Theme.yellow : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }
                    MouseArea {
                        id: pauseMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.tm.togglePaused()
                    }
                }
            }

            // Borderless Grouped Process Table
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 11
                color: Theme.surfaceCard
                border.width: 0
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 0
                    spacing: 0

                    // Sticky Header with live column totals
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        Layout.minimumHeight: 40
                        Layout.preferredHeight: 40
                        Layout.maximumHeight: 40
                        topLeftRadius: 11
                        topRightRadius: 11
                        bottomLeftRadius: 0
                        bottomRightRadius: 0
                        color: Theme.alpha(Theme.textWhite, 0.07)

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 4

                        Item {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.preferredWidth: 0
                            Layout.fillHeight: true
                            ColumnLayout {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 0
                                Text { text: view.tm.procsTotal + " processes"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Text { text: "Name" + view.sortCaret("name"); color: view.tm.sortBy === "name" ? Theme.accent : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: view.tm.toggleSort("name") }
                        }

                        Item {
                            Layout.minimumWidth: view.colPidW
                            Layout.preferredWidth: view.colPidW
                            Layout.maximumWidth: view.colPidW
                            Layout.fillHeight: true
                            Text { anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.bottomMargin: 5; text: "PID"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                        }

                        Item {
                            Layout.minimumWidth: view.colCpuW
                            Layout.preferredWidth: view.colCpuW
                            Layout.maximumWidth: view.colCpuW
                            Layout.fillHeight: true
                            ColumnLayout {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 0
                                Text { Layout.alignment: Qt.AlignRight; text: Math.round(view.tm.cpuPct) + "%"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Text { Layout.alignment: Qt.AlignRight; text: "CPU" + view.sortCaret("cpu"); color: view.tm.sortBy === "cpu" ? Theme.accent : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: view.tm.toggleSort("cpu") }
                        }

                        Item {
                            Layout.minimumWidth: view.colRamW
                            Layout.preferredWidth: view.colRamW
                            Layout.maximumWidth: view.colRamW
                            Layout.fillHeight: true
                            ColumnLayout {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 0
                                Text { Layout.alignment: Qt.AlignRight; text: Math.round(view.tm.ramPct) + "%"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Text { Layout.alignment: Qt.AlignRight; text: "Memory" + view.sortCaret("ram"); color: view.tm.sortBy === "ram" ? Theme.mauve : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: view.tm.toggleSort("ram") }
                        }

                        Item {
                            Layout.minimumWidth: view.colDiskW
                            Layout.preferredWidth: view.colDiskW
                            Layout.maximumWidth: view.colDiskW
                            Layout.fillHeight: true
                            ColumnLayout {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 0
                                Text { Layout.alignment: Qt.AlignRight; text: view.tm.formatRateShort(view.tm.diskReadBps + view.tm.diskWriteBps); color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Text { Layout.alignment: Qt.AlignRight; text: "Disk I/O" + view.sortCaret("disk"); color: view.tm.sortBy === "disk" ? Theme.yellow : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: view.tm.toggleSort("disk") }
                        }

                        Item {
                            Layout.minimumWidth: view.colNetW
                            Layout.preferredWidth: view.colNetW
                            Layout.maximumWidth: view.colNetW
                            Layout.fillHeight: true
                            ColumnLayout {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 0
                                Text { Layout.alignment: Qt.AlignRight; text: view.tm.formatRateShort(view.tm.netRxBps + view.tm.netTxBps); color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Text { Layout.alignment: Qt.AlignRight; text: "Network" + view.sortCaret("net"); color: view.tm.sortBy === "net" ? Theme.green : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: view.tm.toggleSort("net") }
                        }

                        Item {
                            Layout.minimumWidth: view.colGpuW
                            Layout.preferredWidth: view.colGpuW
                            Layout.maximumWidth: view.colGpuW
                            Layout.fillHeight: true
                            ColumnLayout {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 0
                                Text { Layout.alignment: Qt.AlignRight; text: Math.round(view.tm.gpuPct) + "%"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Text { Layout.alignment: Qt.AlignRight; text: "GPU" + view.sortCaret("gpu"); color: view.tm.sortBy === "gpu" ? Theme.pink : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: view.tm.toggleSort("gpu") }
                        }
                    }

                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 1
                        color: Theme.surfaceChip
                    }
                }

                // Virtualized grouped ListView
                ListView {
                    id: list
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: view.unifiedModel
                    boundsBehavior: Flickable.StopAtBounds
                    cacheBuffer: 180

                    onMovingChanged: view.tm.setListMoving(moving)
                    onMovementStarted: ctxMenu.close()

                    delegate: TaskProcessRow {
                        width: list.width
                        tm: view.tm
                        coordRoot: view
                        colPidW: view.colPidW
                        colCpuW: view.colCpuW
                        colRamW: view.colRamW
                        colDiskW: view.colDiskW
                        colNetW: view.colNetW
                        colGpuW: view.colGpuW
                        onContextMenuRequested: (vx, vy, rKey, pid, label, winAddr, state, isTray) => {
                            ctxMenu.openForRow(vx, vy, rKey, pid, label, winAddr, state, isTray);
                        }
                        }
                    }
                }
            }
        }
    }

    TaskProcessContextMenu {
        id: ctxMenu
        anchors.fill: parent
        z: 100
        tm: view.tm
    }
}
