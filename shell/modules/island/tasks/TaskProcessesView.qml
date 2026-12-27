import QtQuick
import QtQuick.Layouts
import "../../../config"

// Split-pane Processes View coordinating TaskSystemInfoPane, sortable header bar,
// virtualized ListView (TaskProcessRow), and TaskProcessContextMenu.
Item {
    id: view

    required property var tm
    required property var unifiedModel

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

    function closeContextMenu() {
        return ctxMenu.close();
    }

    RowLayout {
        id: mainSplit
        anchors.fill: parent
        spacing: 10

        TaskSystemInfoPane {
            visible: view.tm.inspectorOpen && view.tm.selectedRowKey.length === 0
            tm: view.tm
        }

        TaskProcessInspector {
            visible: view.tm.inspectorOpen && view.tm.selectedRowKey.length > 0
            tm: view.tm
        }

        // Right: Grouped Process Table
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 11
            color: Theme.surfaceCard
            border.width: 1
            border.color: Theme.surfaceBorderSubtle
            clip: true

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 1
                spacing: 0

                // Sticky Header with live column totals
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.minimumHeight: 40
                    Layout.preferredHeight: 40
                    Layout.maximumHeight: 40
                    topLeftRadius: 10
                    topRightRadius: 10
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

    TaskProcessContextMenu {
        id: ctxMenu
        anchors.fill: parent
        z: 100
        tm: view.tm
    }
}
