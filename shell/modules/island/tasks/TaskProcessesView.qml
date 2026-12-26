import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import "../../../config"
import "../../../services"

// Argus-style split-pane Processes View: Grouped table with heatmaps + collapsible This PC System Info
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

    RowLayout {
        id: mainSplit
        anchors.fill: parent
        spacing: 10

    // LEFT: Collapsible System Info Pane (This PC — airy borderless layout)
    Rectangle {
        id: inspector
        visible: view.tm.inspectorOpen
        Layout.preferredWidth: 262
        Layout.fillHeight: true
        radius: 11
        color: Theme.surfaceCard
        clip: true

        // MODE A: This PC Overview (always shown)
        Flickable {
            id: pcFlick
            visible: true
            anchors.fill: parent
            anchors.margins: 12
            contentHeight: pcCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: pcCol
                width: parent.width
                height: Math.max(pcFlick.height, implicitHeight)
                spacing: 0

                function formatDeviceInfo() {
                    const raw = String(view.tm.staticInfo.hostModel || "Linux Workstation").trim();
                    const board = view.tm.staticInfo.boardName ? ("Board " + view.tm.staticInfo.boardName) : "";
                    const inch = Number(view.tm.staticInfo.displayInch || 0);
                    const m = raw.match(/^(.*?)\s+(2-in-1\s+Laptop|Laptop|Notebook|Desktop)\s+(.*)$/i);
                    if (m) {
                        const base = m[1].trim();
                        const form = m[2].trim();
                        const sku = m[3].trim();
                        const title = inch > 0 ? (base + " " + Math.round(inch) + "-inch") : base;
                        const sub = [form, sku, board].filter(s => s.length > 0).join(" · ");
                        return { val: title, sub: sub };
                    }
                    return { val: raw, sub: board || "Workstation" };
                }

                readonly property var devInfo: pcCol.formatDeviceInfo()
                readonly property string inputCap: {
                    const t = !!view.tm.staticInfo.hasTouch;
                    const p = !!view.tm.staticInfo.hasPen;
                    if (t && p) return "Touch & Pen";
                    if (t) return "Touch";
                    if (p) return "Pen";
                    return "Standard";
                }
                readonly property string shortCpu: String(view.tm.staticInfo.cpuModel || "CPU").replace(/^Intel\s+/i, "")
                readonly property string shortGpu: String(view.tm.staticInfo.gpuModel || "Intel Graphics").replace(/^Intel\s+/i, "")
                readonly property string shortDisk: {
                    const m = (view.tm.staticInfo.disks && view.tm.staticInfo.disks.length > 0)
                        ? String(view.tm.staticInfo.disks[0].model) : "NVMe Drive";
                    return m.replace(/\s+HFS[0-9A-Z]+$/i, "");
                }

                // ---- Top Hero: Device Identity (macOS "About This Mac" style) ----
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    Layout.bottomMargin: 10
                    spacing: 4

                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        width: 34
                        height: 34
                        radius: 10
                        color: "#1ab4befe"
                        Text {
                            anchors.centerIn: parent
                            text: "󰌢"
                            color: "#b4befe"
                            font.family: Theme.fontIcon
                            font.pixelSize: 17
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: pcCol.devInfo.val
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: pcCol.devInfo.sub
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }
                }

                Rectangle { Layout.fillWidth: true; height: 1; color: "#16ffffff" }

                // ---- Clean 2-Column Key-Value Hardware & OS Spec Table ----
                Repeater {
                    model: [
                        {
                            key: "System",
                            val: (view.tm.staticInfo.osName || "Arch Linux")
                                + (view.tm.staticInfo.arch ? (" · " + view.tm.staticInfo.arch) : ""),
                            sub: [
                                view.tm.staticInfo.kernel ? String(view.tm.staticInfo.kernel) : "",
                                view.tm.staticInfo.session ? String(view.tm.staticInfo.session) : ""
                            ].filter(s => s.length > 0).join(" · ")
                        },
                        {
                            key: "CPU",
                            val: pcCol.shortCpu,
                            sub: (view.tm.staticInfo.cpuCores || 0) + "C / " + (view.tm.staticInfo.cpuThreads || 0) + "T · Up to " + Number(view.tm.staticInfo.cpuMaxGhz || 0).toFixed(1) + " GHz"
                        },
                        {
                            key: "Memory",
                            val: view.tm.ramTotalGb.toFixed(1) + " GB RAM",
                            sub: "ZRAM " + (Number(view.tm.staticInfo.zramTotalKb || 0) / 1048576).toFixed(0) + " GB"
                        },
                        {
                            key: "Graphics",
                            val: pcCol.shortGpu,
                            sub: "Driver: " + (view.tm.gpuDriver || "drm")
                                + (view.tm.gpuMaxMhz > 0 ? (" · " + view.tm.gpuMaxMhz + " MHz") : "")
                        },
                        {
                            key: "Display",
                            val: (view.tm.staticInfo.displayMode ? String(view.tm.staticInfo.displayMode).replace("x", "×") : "Display")
                                + (Number(view.tm.staticInfo.displayHz || 0) > 0 ? (" @ " + view.tm.staticInfo.displayHz + "Hz") : ""),
                            sub: [
                                Number(view.tm.staticInfo.displayInch || 0) > 0 ? (Number(view.tm.staticInfo.displayInch).toFixed(1) + "\"") : "",
                                pcCol.inputCap
                            ].filter(s => s.length > 0).join(" · ")
                        },
                        {
                            key: "Storage",
                            val: Number(view.tm.staticInfo.rootUsedGb || 0).toFixed(0) + " / " + Number(view.tm.staticInfo.rootTotalGb || 0).toFixed(0) + " GB · " + (view.tm.staticInfo.rootFs || "ext4"),
                            sub: pcCol.shortDisk
                        },
                        {
                            key: "Battery",
                            val: (Number(view.tm.staticInfo.batDesignWh || 0) > 0)
                                ? (Number(view.tm.staticInfo.batFullWh || 0).toFixed(1) + " / " + Number(view.tm.staticInfo.batDesignWh || 0).toFixed(1) + " Wh · " + (view.tm.staticInfo.batHealthPct || 0) + "%")
                                : "AC Power",
                            sub: (view.tm.staticInfo.batModel || "")
                                + (view.tm.staticInfo.batTech ? (" · " + view.tm.staticInfo.batTech) : "")
                        }
                    ]

                    delegate: ColumnLayout {
                        required property int index
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 0

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.topMargin: 4
                            Layout.bottomMargin: 4
                            spacing: 8

                            Text {
                                Layout.preferredWidth: 54
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: 1
                                text: modelData.key
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignRight
                                    text: modelData.val
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }

                                Text {
                                    visible: modelData.sub.length > 0
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignRight
                                    text: modelData.sub
                                    color: Theme.textSubtext0
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        Rectangle {
                            visible: index < 6
                            Layout.fillWidth: true
                            height: 1
                            color: "#0effffff"
                        }
                    }
                }
            }
        }

        // MODE B: Selected Process Inspector (disabled — actions moved to right-click context menu)
        Flickable {
            id: selFlick
            visible: false
            anchors.fill: parent
            anchors.margins: 12
            contentHeight: selCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            readonly property var sel: view.tm.selectedRowInfo
            readonly property var ins: view.tm.inspectData
            readonly property bool isStopped: (sel.state === "T" || sel.state === "t")

            ColumnLayout {
                id: selCol
                width: parent.width
                spacing: 8

                // Header
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 6

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Text {
                            Layout.fillWidth: true
                            text: selFlick.sel.name || "Process"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Text {
                            text: selFlick.sel.isTray
                                ? "System Tray App"
                                : ("PID " + (selFlick.sel.pid || 0) + (selFlick.ins.threads ? (" · " + selFlick.ins.threads + " thr") : "") + (selFlick.ins.fds ? (" · " + selFlick.ins.fds + " FDs") : ""))
                            color: Theme.textMuted
                            font.family: Theme.fontIcon
                            font.pixelSize: 9
                        }
                    }

                    Rectangle {
                        width: 22
                        height: 22
                        radius: 6
                        color: clsSelMouse.containsMouse ? "#28ffffff" : "#14ffffff"
                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                        }
                        MouseArea {
                            id: clsSelMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.clearSelection()
                        }
                    }
                }

                // State badge row
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 5
                    Rectangle {
                        visible: !selFlick.sel.isTray
                        implicitWidth: stBadgeTxt.implicitWidth + 10
                        implicitHeight: 17
                        radius: 5
                        color: selFlick.isStopped ? "#28f9e2af" : "#22a6e3a1"
                        Text {
                            id: stBadgeTxt
                            anchors.centerIn: parent
                            text: selFlick.isStopped ? "Suspended" : "Running"
                            color: selFlick.isStopped ? Theme.yellow : Theme.green
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.DemiBold
                        }
                    }
                    Rectangle {
                        visible: (selFlick.sel.badge || "").length > 0
                        implicitWidth: wsBadgeTxt.implicitWidth + 10
                        implicitHeight: 17
                        radius: 5
                        color: "#2289b4fa"
                        Text {
                            id: wsBadgeTxt
                            anchors.centerIn: parent
                            text: selFlick.sel.badge || ""
                            color: Theme.accent
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                    }
                    Item { Layout.fillWidth: true }
                }

                // 2x2 live metric grid
                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    rowSpacing: 6
                    columnSpacing: 6
                    visible: !selFlick.sel.isTray

                    Rectangle {
                        Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 42; radius: 7; color: "#0effffff"
                        ColumnLayout {
                            anchors.centerIn: parent; spacing: 1
                            Text { Layout.alignment: Qt.AlignHCenter; text: "CPU"; color: "#89b4fa"; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Text { Layout.alignment: Qt.AlignHCenter; text: view.tm.formatCpu(selFlick.sel.cpu || 0); color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 42; radius: 7; color: "#0effffff"
                        ColumnLayout {
                            anchors.centerIn: parent; spacing: 1
                            Text { Layout.alignment: Qt.AlignHCenter; text: "MEMORY"; color: "#cba6f7"; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Text { Layout.alignment: Qt.AlignHCenter; text: view.tm.formatRam(selFlick.sel.rssKb || 0); color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 42; radius: 7; color: "#0effffff"
                        ColumnLayout {
                            anchors.centerIn: parent; spacing: 1
                            Text { Layout.alignment: Qt.AlignHCenter; text: "DISK I/O"; color: "#f9e2af"; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Text { Layout.alignment: Qt.AlignHCenter; text: view.tm.formatRateOrZero(selFlick.sel.diskBps || 0); color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true; Layout.preferredWidth: 1; implicitHeight: 42; radius: 7; color: "#0effffff"
                        ColumnLayout {
                            anchors.centerIn: parent; spacing: 1
                            Text { Layout.alignment: Qt.AlignHCenter; text: "GPU / VRAM"; color: "#f5c2e7"; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: (Number(selFlick.sel.gpu || 0).toFixed(1)) + "% · " + Math.round(Number(selFlick.sel.vramKb || 0) / 1024) + "M"
                                color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold
                            }
                        }
                    }
                }

                // Network (TCP) full-width tile
                Rectangle {
                    visible: !selFlick.sel.isTray
                    Layout.fillWidth: true
                    implicitHeight: 36
                    radius: 7
                    color: "#0effffff"
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 6
                        Text { text: "NETWORK (TCP)"; color: "#a6e3a1"; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: "↓ " + view.tm.formatRateShort(selFlick.sel.netRxBps || 0) + "  ·  ↑ " + view.tm.formatRateShort(selFlick.sel.netTxBps || 0)
                            color: Number(selFlick.sel.netBps || 0) >= 1024 ? "#a6e3a1" : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                    }
                }

                // Executable & cmdline card
                Rectangle {
                    visible: !selFlick.sel.isTray && ((selFlick.ins.exe || "").length > 0 || (selFlick.ins.cmdline || "").length > 0)
                    Layout.fillWidth: true
                    implicitHeight: pathCol.implicitHeight + 14
                    radius: 8
                    color: "#0effffff"

                    ColumnLayout {
                        id: pathCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 8
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: false
                            Text { text: "EXECUTABLE"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                implicitWidth: cpTxt.implicitWidth + 10
                                implicitHeight: 16
                                radius: 4
                                color: cpMouse.containsMouse ? "#28ffffff" : "#18ffffff"
                                Text { id: cpTxt; anchors.centerIn: parent; text: "Copy"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 8 }
                                MouseArea {
                                    id: cpMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const txt = String(view.tm.inspectData.cmdline || view.tm.inspectData.exe || "");
                                        if (txt.length > 0) Quickshell.execDetached(["wl-copy", "--", txt]);
                                    }
                                }
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: view.tm.inspectData.exe || "—"
                            color: Theme.textPrimary
                            font.family: Theme.fontIcon
                            font.pixelSize: 9
                            wrapMode: Text.WrapAnywhere
                            maximumLineCount: 2
                            elide: Text.ElideMiddle
                        }
                        Text {
                            visible: (view.tm.inspectData.cwd || "").length > 0
                            Layout.fillWidth: true
                            text: "cwd: " + (view.tm.inspectData.cwd || "")
                            color: Theme.textMuted
                            font.family: Theme.fontIcon
                            font.pixelSize: 8
                            wrapMode: Text.WrapAnywhere
                            maximumLineCount: 1
                            elide: Text.ElideMiddle
                        }
                        Text {
                            visible: (view.tm.inspectData.cmdline || "").length > 0
                            Layout.fillWidth: true
                            text: view.tm.inspectData.cmdline || ""
                            color: Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 8
                            wrapMode: Text.WrapAnywhere
                            maximumLineCount: 3
                            elide: Text.ElideRight
                        }
                    }
                }

                // Action Buttons
                Rectangle {
                    visible: selFlick.sel.kind === "app" && !selFlick.sel.isTray
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: 7
                    color: focMouse.containsMouse ? "#3589b4fa" : "#2289b4fa"
                    border.width: 1
                    border.color: "#4489b4fa"
                    Text {
                        anchors.centerIn: parent
                        text: "↗  Focus Window"
                        color: "#89b4fa"
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        id: focMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.tm.focusSelectedWindow(view.tm.selectedRowKey)
                    }
                }

                RowLayout {
                    visible: !selFlick.sel.isTray && Number(selFlick.sel.pid || 0) > 1
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 6

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        implicitHeight: 27
                        radius: 7
                        color: susActMouse.containsMouse ? "#35f9e2af" : "#1ef9e2af"
                        Text {
                            anchors.centerIn: parent
                            text: view.tm.selectedRowInfo.state === "T" ? "▶ Resume" : "⏸ Suspend"
                            color: Theme.yellow
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }
                        MouseArea {
                            id: susActMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.toggleSuspendPid(view.tm.selectedRowInfo.pid, view.tm.selectedRowInfo.state === "T")
                        }
                    }

                    Rectangle {
                        id: termBtn
                        readonly property string kKey: "term:" + view.tm.selectedRowKey
                        readonly property bool armed: view.tm.confirmKillKey === kKey
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        implicitHeight: 27
                        radius: 7
                        color: termBtn.armed ? "#48f38ba8" : (termMouse.containsMouse ? "#30f38ba8" : "#1ef38ba8")
                        Text {
                            anchors.centerIn: parent
                            text: termBtn.armed ? "Confirm End" : "End"
                            color: Theme.red
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                        MouseArea {
                            id: termMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.requestKill("term:" + view.tm.selectedRowKey, view.tm.selectedRowInfo.pid, "TERM")
                        }
                    }
                }

                Rectangle {
                    id: killBtn
                    visible: !selFlick.sel.isTray && Number(selFlick.sel.pid || 0) > 1
                    readonly property string kKey: "kill:" + view.tm.selectedRowKey
                    readonly property bool armed: view.tm.confirmKillKey === kKey
                    Layout.fillWidth: true
                    implicitHeight: 27
                    radius: 7
                    color: killBtn.armed ? "#60f38ba8" : (killMouse.containsMouse ? "#35f38ba8" : "#16ffffff")
                    border.width: 1
                    border.color: killBtn.armed ? "#ccf38ba8" : "#22f38ba8"
                    Text {
                        anchors.centerIn: parent
                        text: killBtn.armed
                            ? "Click again to Force Kill"
                            : (view.tm.selectedRowInfo.kind === "app" ? "Force Kill App Tree" : "Force Kill (SIGKILL)")
                        color: Theme.red
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        id: killMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (view.tm.selectedRowInfo.kind === "app") {
                                view.tm.requestKillTree("kill:" + view.tm.selectedRowKey, view.tm.appTreePids[view.tm.selectedRowKey] || [view.tm.selectedRowInfo.pid]);
                            } else {
                                view.tm.requestKill("kill:" + view.tm.selectedRowKey, view.tm.selectedRowInfo.pid, "KILL");
                            }
                        }
                    }
                }

                // Tray fallback button
                Rectangle {
                    visible: !!selFlick.sel.isTray
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: 7
                    color: trMouse.containsMouse ? "#35f9e2af" : "#20f9e2af"
                    Text {
                        anchors.centerIn: parent
                        text: "Activate Tray App"
                        color: Theme.yellow
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        id: trMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.tm.activateTrayRow(view.tm.selectedRowKey)
                    }
                }
            }
        }
    }

    // RIGHT: Grouped Process Table
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 11
        color: Theme.surfaceCard
        border.width: 1
        border.color: "#16ffffff"
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 1
            spacing: 0

            // Sticky Header with live column totals above each header name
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
                color: "#12ffffff"

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 4

                    // Name column header
                    Item {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 0
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 0
                            Text {
                                text: view.tm.procsTotal + " processes"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            Text {
                                text: "Name" + view.sortCaret("name")
                                color: view.tm.sortBy === "name" ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.toggleSort("name")
                        }
                    }

                    // PID
                    Item {
                        Layout.minimumWidth: view.colPidW
                        Layout.preferredWidth: view.colPidW
                        Layout.maximumWidth: view.colPidW
                        Layout.fillHeight: true
                        Text {
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 5
                            text: "PID"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                        }
                    }

                    // CPU
                    Item {
                        Layout.minimumWidth: view.colCpuW
                        Layout.preferredWidth: view.colCpuW
                        Layout.maximumWidth: view.colCpuW
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 0
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: Math.round(view.tm.cpuPct) + "%"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: "CPU" + view.sortCaret("cpu")
                                color: view.tm.sortBy === "cpu" ? "#89b4fa" : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.toggleSort("cpu")
                        }
                    }

                    // Memory
                    Item {
                        Layout.minimumWidth: view.colRamW
                        Layout.preferredWidth: view.colRamW
                        Layout.maximumWidth: view.colRamW
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 0
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: Math.round(view.tm.ramPct) + "%"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: "Memory" + view.sortCaret("ram")
                                color: view.tm.sortBy === "ram" ? "#cba6f7" : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.toggleSort("ram")
                        }
                    }

                    // Disk I/O
                    Item {
                        Layout.minimumWidth: view.colDiskW
                        Layout.preferredWidth: view.colDiskW
                        Layout.maximumWidth: view.colDiskW
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 0
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: view.tm.formatRateShort(view.tm.diskReadBps + view.tm.diskWriteBps)
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: "Disk I/O" + view.sortCaret("disk")
                                color: view.tm.sortBy === "disk" ? "#f9e2af" : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.toggleSort("disk")
                        }
                    }

                    // Network (TCP)
                    Item {
                        Layout.minimumWidth: view.colNetW
                        Layout.preferredWidth: view.colNetW
                        Layout.maximumWidth: view.colNetW
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 0
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: view.tm.formatRateShort(view.tm.netRxBps + view.tm.netTxBps)
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: "Network" + view.sortCaret("net")
                                color: view.tm.sortBy === "net" ? "#a6e3a1" : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.toggleSort("net")
                        }
                    }

                    // GPU
                    Item {
                        Layout.minimumWidth: view.colGpuW
                        Layout.preferredWidth: view.colGpuW
                        Layout.maximumWidth: view.colGpuW
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 0
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: Math.round(view.tm.gpuPct) + "%"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.alignment: Qt.AlignRight
                                text: "GPU" + view.sortCaret("gpu")
                                color: view.tm.sortBy === "gpu" ? "#f5c2e7" : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.toggleSort("gpu")
                        }
                    }
                }

                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 1
                    color: "#18ffffff"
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

                onMovingChanged: view.tm.listMoving = moving

                delegate: Item {
                    id: rowItem
                    required property int index
                    required property string rowKey
                    required property string rowKind
                    required property bool isTray
                    required property bool hasKids
                    required property string title
                    required property string subtitle
                    required property string iconSrc
                    required property string badge
                    required property string winAddr
                    required property int pid
                    required property string state
                    required property int treeCount
                    required property real cpu
                    required property real rssKb
                    required property real diskBps
                    required property real netBps
                    required property real netRxBps
                    required property real netTxBps
                    required property real gpu
                    required property real vramKb
                    required property string comm
                    required property int sectionCount

                    readonly property string rKind: rowItem.rowKind
                    readonly property string rKey: rowItem.rowKey
                    readonly property bool isSelected: view.tm.selectedRowKey === rKey && rKind !== "section"
                    readonly property bool isSuspended: rowItem.state === "T" || rowItem.state === "t"
                    readonly property bool isAppsSec: rKey === "sec:APPS"
                    readonly property bool secExpanded: isAppsSec ? view.tm.groupAppsOpen : view.tm.groupBgOpen

                    width: list.width
                    height: rKind === "section" ? 28 : (rKind === "child" ? 27 : 31)

                    // Row background (section / selected / hover)
                    Rectangle {
                        anchors.fill: parent
                        anchors.leftMargin: rowItem.rKind === "section" ? 0 : 4
                        anchors.rightMargin: rowItem.rKind === "section" ? 0 : 4
                        anchors.topMargin: 1
                        anchors.bottomMargin: 1
                        radius: rowItem.rKind === "section" ? 0 : 6
                        color: {
                            if (rowItem.rKind === "section") return "#0effffff";
                            if (rowItem.isSelected) return "#2affffff";
                            if (rowMouse.containsMouse) return "#16ffffff";
                            return "transparent";
                        }
                    }

                    // SECTION HEADER ROW
                    RowLayout {
                        visible: rowItem.rKind === "section"
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.preferredWidth: 0
                            Layout.fillHeight: false
                            clip: true
                            spacing: 6

                            Text {
                                text: rowItem.secExpanded ? "▾" : "▸"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                            Rectangle {
                                width: 3
                                height: 12
                                radius: 1.5
                                color: rowItem.isAppsSec ? "#89b4fa" : "#f5c2e7"
                            }
                            Text {
                                text: rowItem.title
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                            Rectangle {
                                implicitWidth: secCntTxt.implicitWidth + 10
                                implicitHeight: 15
                                radius: 7.5
                                color: rowItem.isAppsSec ? "#2689b4fa" : "#26f5c2e7"
                                Text {
                                    id: secCntTxt
                                    anchors.centerIn: parent
                                    text: String(rowItem.sectionCount)
                                    color: rowItem.isAppsSec ? "#89b4fa" : "#f5c2e7"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                }
                            }
                            Item { Layout.fillWidth: true }
                        }

                        Item { Layout.minimumWidth: view.colPidW; Layout.preferredWidth: view.colPidW; Layout.maximumWidth: view.colPidW; height: 1 }

                        Text {
                            Layout.minimumWidth: view.colCpuW
                            Layout.preferredWidth: view.colCpuW
                            Layout.maximumWidth: view.colCpuW
                            horizontalAlignment: Text.AlignRight
                            text: view.tm.formatCpu(rowItem.cpu)
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                        Text {
                            Layout.minimumWidth: view.colRamW
                            Layout.preferredWidth: view.colRamW
                            Layout.maximumWidth: view.colRamW
                            horizontalAlignment: Text.AlignRight
                            text: view.tm.formatRam(rowItem.rssKb)
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                        Text {
                            Layout.minimumWidth: view.colDiskW
                            Layout.preferredWidth: view.colDiskW
                            Layout.maximumWidth: view.colDiskW
                            horizontalAlignment: Text.AlignRight
                            text: view.tm.formatRateOrZero(rowItem.diskBps)
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                        Text {
                            Layout.minimumWidth: view.colNetW
                            Layout.preferredWidth: view.colNetW
                            Layout.maximumWidth: view.colNetW
                            horizontalAlignment: Text.AlignRight
                            text: view.tm.formatRateOrZero(rowItem.netBps)
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                        Text {
                            Layout.minimumWidth: view.colGpuW
                            Layout.preferredWidth: view.colGpuW
                            Layout.maximumWidth: view.colGpuW
                            horizontalAlignment: Text.AlignRight
                            text: rowItem.gpu >= 0.1 ? (rowItem.gpu.toFixed(1) + "%") : "0%"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                    }

                    // DATA ROW (app / child / proc)
                    RowLayout {
                        visible: rowItem.rKind !== "section"
                        anchors.fill: parent
                        anchors.leftMargin: rowItem.rKind === "child" ? 28 : 10
                        anchors.rightMargin: 10
                        spacing: 4

                        // Name cell (strictly bounded & clipped so long names never shift metric columns)
                        Item {
                            id: nameCell
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.preferredWidth: 0
                            Layout.fillHeight: true
                            clip: true

                            TextMetrics {
                                id: nameTitleMetrics
                                font: nameTitle.font
                                text: nameTitle.text
                            }

                            Row {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                // Expand chevron for app trees
                                Rectangle {
                                    id: chevBtn
                                    visible: rowItem.rKind === "app" && rowItem.hasKids
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 16
                                    height: 16
                                    radius: 4
                                    color: chevMouse.containsMouse ? "#28ffffff" : "transparent"
                                    Text {
                                        anchors.centerIn: parent
                                        text: view.tm.expandedAppPids[String(rowItem.pid)] ? "▾" : "▸"
                                        color: Theme.textSecondary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                    }
                                    MouseArea {
                                        id: chevMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        acceptedButtons: Qt.LeftButton
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            view.tm.toggleExpandApp(rowItem.pid);
                                        }
                                    }
                                }
                                Item {
                                    id: chevSpacer
                                    visible: rowItem.rKind === "app" && !rowItem.hasKids
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 16
                                    height: 1
                                }

                                Text {
                                    id: childBranch
                                    visible: rowItem.rKind === "child"
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "└"
                                    color: Theme.textDim
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 10
                                }

                                // App icon / fallback glyph
                                Item {
                                    id: iconWrap
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: rowItem.rKind === "child" ? 10 : 16
                                    height: rowItem.rKind === "child" ? 10 : 16
                                    IconImage {
                                        visible: rowItem.rKind === "app" && rowItem.iconSrc.length > 0
                                        anchors.fill: parent
                                        source: rowItem.iconSrc
                                        mipmap: true
                                    }
                                    Text {
                                        visible: !(rowItem.rKind === "app" && rowItem.iconSrc.length > 0)
                                        anchors.centerIn: parent
                                        text: rowItem.rKind === "app" ? "󰣆" : (rowItem.rKind === "child" ? "·" : "󰒋")
                                        color: rowItem.rKind === "app" ? Theme.accent : Theme.textMuted
                                        font.family: Theme.fontIcon
                                        font.pixelSize: rowItem.rKind === "child" ? 12 : 11
                                    }
                                }

                                Text {
                                    id: nameTitle
                                    anchors.verticalCenter: parent.verticalCenter
                                    readonly property real extrasW:
                                        (chevBtn.visible ? chevBtn.width + 6 : 0)
                                        + (chevSpacer.visible ? chevSpacer.width + 6 : 0)
                                        + (childBranch.visible ? childBranch.implicitWidth + 6 : 0)
                                        + iconWrap.width + 6
                                        + (treePill.visible ? treePill.width + 6 : 0)
                                        + (badgePill.visible ? badgePill.width + 6 : 0)
                                        + (susPill.visible ? susPill.width + 6 : 0)
                                    readonly property real maxTitleW: Math.max(0, nameCell.width - extrasW)
                                    readonly property real naturalW: Math.ceil(Math.max(nameTitleMetrics.advanceWidth, nameTitleMetrics.boundingRect.width)) + 2
                                    width: Math.min(naturalW, maxTitleW)
                                    text: rowItem.rKind === "app" ? rowItem.title : rowItem.comm
                                    color: rowItem.isSuspended ? Theme.textMuted : Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: rowItem.rKind === "child" ? 10 : 11
                                    font.weight: rowItem.rKind === "app" ? Font.Medium : Font.Normal
                                    elide: Text.ElideRight
                                }

                                // Child process count pill
                                Rectangle {
                                    id: treePill
                                    visible: rowItem.rKind === "app" && rowItem.treeCount > 1
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: tcTxt.implicitWidth + 8
                                    height: 14
                                    radius: 7
                                    color: "#1cffffff"
                                    Text {
                                        id: tcTxt
                                        anchors.centerIn: parent
                                        text: String(rowItem.treeCount)
                                        color: Theme.textSecondary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 8
                                        font.weight: Font.Bold
                                    }
                                }

                                // WS / Tray pill
                                Rectangle {
                                    id: badgePill
                                    visible: rowItem.rKind === "app" && rowItem.badge.length > 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: bdTxt.implicitWidth + 7
                                    height: 14
                                    radius: 4
                                    color: rowItem.isTray ? "#22f9e2af" : "#2289b4fa"
                                    Text {
                                        id: bdTxt
                                        anchors.centerIn: parent
                                        text: rowItem.badge
                                        color: rowItem.isTray ? Theme.yellow : Theme.accent
                                        font.family: Theme.fontUI
                                        font.pixelSize: 8
                                        font.weight: Font.DemiBold
                                    }
                                }

                                // Suspended badge
                                Rectangle {
                                    id: susPill
                                    visible: rowItem.isSuspended
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: susTxt.implicitWidth + 8
                                    height: 14
                                    radius: 4
                                    color: "#28f9e2af"
                                    Text {
                                        id: susTxt
                                        anchors.centerIn: parent
                                        text: "Suspended"
                                        color: Theme.yellow
                                        font.family: Theme.fontUI
                                        font.pixelSize: 8
                                        font.weight: Font.DemiBold
                                    }
                                }

                                Text {
                                    id: subTitle
                                    anchors.verticalCenter: parent.verticalCenter
                                    readonly property real availW: Math.max(0, nameCell.width - (nameTitle.extrasW + nameTitle.width + 6))
                                    visible: rowItem.rKind === "app" && rowItem.subtitle.length > 0 && availW >= 18
                                    width: availW
                                    text: rowItem.subtitle
                                    color: Theme.textDim
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        // PID
                        Text {
                            Layout.minimumWidth: view.colPidW
                            Layout.preferredWidth: view.colPidW
                            Layout.maximumWidth: view.colPidW
                            horizontalAlignment: Text.AlignRight
                            text: rowItem.pid > 0 ? String(rowItem.pid) : ""
                            color: Theme.textMuted
                            font.family: Theme.fontIcon
                            font.pixelSize: 10
                        }

                        // CPU heatmap cell
                        Rectangle {
                            Layout.minimumWidth: view.colCpuW
                            Layout.preferredWidth: view.colCpuW
                            Layout.maximumWidth: view.colCpuW
                            Layout.preferredHeight: 22
                            radius: 4
                            color: rowItem.cpu >= 0 ? view.tm.cpuHeatBg(rowItem.cpu) : "transparent"
                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                text: rowItem.cpu >= 0 ? view.tm.formatCpu(rowItem.cpu) : "—"
                                color: rowItem.cpu >= 0 ? view.tm.cpuColor(rowItem.cpu) : Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: rowItem.cpu >= 10 ? Font.DemiBold : Font.Normal
                            }
                        }

                        // Memory heatmap cell
                        Rectangle {
                            Layout.minimumWidth: view.colRamW
                            Layout.preferredWidth: view.colRamW
                            Layout.maximumWidth: view.colRamW
                            Layout.preferredHeight: 22
                            radius: 4
                            color: rowItem.rssKb > 0 ? view.tm.ramHeatBg(rowItem.rssKb) : "transparent"
                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                text: rowItem.rssKb > 0 ? view.tm.formatRam(rowItem.rssKb) : "—"
                                color: rowItem.rssKb >= 1048576 ? Theme.textPrimary : (rowItem.rssKb > 0 ? Theme.textSecondary : Theme.textDim)
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: rowItem.rssKb >= 1048576 ? Font.DemiBold : Font.Normal
                            }
                        }

                        // Disk I/O heatmap cell
                        Rectangle {
                            Layout.minimumWidth: view.colDiskW
                            Layout.preferredWidth: view.colDiskW
                            Layout.maximumWidth: view.colDiskW
                            Layout.preferredHeight: 22
                            radius: 4
                            color: rowItem.diskBps > 51200 ? view.tm.diskHeatBg(rowItem.diskBps) : "transparent"
                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                text: rowItem.pid > 0 ? view.tm.formatRateOrZero(rowItem.diskBps) : "—"
                                color: rowItem.diskBps >= 524288 ? Theme.yellow : (rowItem.diskBps > 0 ? Theme.textSecondary : Theme.textDim)
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }
                        }

                        // Network (TCP) heatmap cell
                        Rectangle {
                            Layout.minimumWidth: view.colNetW
                            Layout.preferredWidth: view.colNetW
                            Layout.maximumWidth: view.colNetW
                            Layout.preferredHeight: 22
                            radius: 4
                            color: rowItem.netBps >= 1024 ? view.tm.netHeatBg(rowItem.netBps) : "transparent"
                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                text: rowItem.pid > 0 ? view.tm.formatRateOrZero(rowItem.netBps) : "—"
                                color: rowItem.netBps >= 1024 ? "#a6e3a1" : Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: rowItem.netBps >= 102400 ? Font.DemiBold : Font.Normal
                            }
                        }

                        // GPU heatmap cell
                        Rectangle {
                            Layout.minimumWidth: view.colGpuW
                            Layout.preferredWidth: view.colGpuW
                            Layout.maximumWidth: view.colGpuW
                            Layout.preferredHeight: 22
                            radius: 4
                            color: rowItem.gpu >= 0.5 ? view.tm.gpuHeatBg(rowItem.gpu) : "transparent"
                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                text: rowItem.gpu >= 0 ? (rowItem.gpu >= 0.1 ? (rowItem.gpu.toFixed(1) + "%") : "0%") : "—"
                                color: rowItem.gpu >= 0.1 ? view.tm.gpuColor(rowItem.gpu) : Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: rowItem.gpu >= 5 ? Font.DemiBold : Font.Normal
                            }
                        }
                    }

                    MouseArea {
                        id: rowMouse
                        z: -1
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            if (rowItem.rKind === "section") {
                                if (mouse.button === Qt.LeftButton) {
                                    view.tm.toggleGroupSection(rowItem.isAppsSec ? "apps" : "bg");
                                }
                                return;
                            }
                            view.tm.selectRow(rowItem.rKey, rowItem.rowKind, rowItem.pid, rowItem.isTray ? rowItem.title : (rowItem.title || rowItem.comm), rowItem.badge, rowItem.winAddr, rowItem.isTray, rowItem.state, rowItem.cpu, rowItem.rssKb, rowItem.diskBps, rowItem.netBps, rowItem.netRxBps, rowItem.netTxBps, rowItem.gpu, rowItem.vramKb);
                            if (mouse.button === Qt.RightButton) {
                                const pt = rowMouse.mapToItem(view, mouse.x, mouse.y);
                                const label = rowItem.isTray ? (rowItem.title || "Tray App") : (rowItem.title || rowItem.comm || ("PID " + rowItem.pid));
                                ctxMenu.openForRow(pt.x, pt.y, rowItem.rKey, rowItem.pid, label, rowItem.winAddr, rowItem.state, rowItem.isTray);
                            }
                        }
                        onDoubleClicked: mouse => {
                            if (mouse.button === Qt.LeftButton && rowItem.rKind === "app" && !rowItem.isTray) {
                                view.tm.focusSelectedWindow(rowItem.rKey);
                            }
                        }
                    }
                }
            }
        }
    }

    } // end mainSplit

    // ---- RIGHT-CLICK PROCESS CONTEXT MENU (floating overlay outside RowLayout) ----
    Item {
        id: ctxLayer
        anchors.fill: parent
        z: 100

        MouseArea {
            id: ctxBackdrop
            anchors.fill: parent
            visible: ctxMenu.visible
            z: 90
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: ctxMenu.close()
        }

        Rectangle {
            id: ctxMenu
            visible: false
            z: 100
            width: 214
            height: ctxCol.implicitHeight + 12
            x: Math.max(8, Math.min(view.width - width - 8, anchorX))
            y: Math.max(8, Math.min(view.height - height - 8, anchorY))
            radius: 12
            color: "#d1484850"
            transformOrigin: Item.TopLeft

            property real anchorX: 0
            property real anchorY: 0
            property string targetKey: ""
            property int targetPid: 0
            property string targetName: ""
            property string targetWinAddr: ""
            property string targetState: ""
            property bool targetIsTray: false
            property bool prioOpen: false
            property string confirmAction: "" // "" | "term" | "kill"

            opacity: visible ? 1.0 : 0.0
            scale: visible ? 1.0 : 0.96
            Behavior on opacity { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

            function openForRow(mx, my, rKey, pid, name, winAddr, state, isTray) {
                targetKey = rKey;
                targetPid = pid || 0;
                targetName = name || (isTray ? "Tray App" : ("PID " + pid));
                targetWinAddr = winAddr || "";
                targetState = state || "";
                targetIsTray = !!isTray;
                prioOpen = false;
                confirmAction = "";
                anchorX = mx + 6;
                anchorY = my + 6;
                visible = true;
            }

            function close() {
                visible = false;
                prioOpen = false;
                confirmAction = "";
            }

            ColumnLayout {
                id: ctxCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 2

                // Header: Process Name + PID / Tray Pill
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 6
                    Layout.rightMargin: 4
                    Layout.topMargin: 2
                    Layout.bottomMargin: 4
                    spacing: 6

                    Text {
                        Layout.fillWidth: true
                        text: ctxMenu.targetName
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        implicitWidth: pidChipTxt.implicitWidth + 10
                        implicitHeight: 17
                        radius: 5
                        color: ctxMenu.targetIsTray ? "#22f9e2af" : "#16ffffff"
                        Text {
                            id: pidChipTxt
                            anchors.centerIn: parent
                            text: ctxMenu.targetIsTray
                                ? (ctxMenu.targetPid > 0 ? ("Tray · " + ctxMenu.targetPid) : "Tray")
                                : String(ctxMenu.targetPid)
                            color: ctxMenu.targetIsTray ? Theme.yellow : Theme.textSubtext0
                            font.family: Theme.fontIcon
                            font.pixelSize: 9
                        }
                    }
                }

                Rectangle { Layout.fillWidth: true; Layout.bottomMargin: 2; height: 1; color: "#16ffffff" }

                // Activate Tray App (System Tray rows)
                Rectangle {
                    visible: ctxMenu.targetIsTray
                    Layout.fillWidth: true
                    height: 28
                    radius: 7
                    color: trayCtxMouse.containsMouse ? "#28f9e2af" : "transparent"
                    Behavior on color { ColorAnimation { duration: 90 } }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8
                        Text {
                            Layout.preferredWidth: 16
                            horizontalAlignment: Text.AlignHCenter
                            text: "󰖲"
                            color: Theme.yellow
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }
                        Text {
                            text: "Open tray app"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                        Item { Layout.fillWidth: true }
                    }
                    MouseArea {
                        id: trayCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onEntered: ctxMenu.prioOpen = false
                        onClicked: { view.tm.activateTrayRow(ctxMenu.targetKey); ctxMenu.close(); }
                    }
                }

                // Focus window (Hyprland windows only)
                Rectangle {
                    visible: !ctxMenu.targetIsTray && ctxMenu.targetWinAddr.length > 0
                    Layout.fillWidth: true
                    height: 28
                    radius: 7
                    color: focusCtxMouse.containsMouse ? "#2489b4fa" : "transparent"
                    Behavior on color { ColorAnimation { duration: 90 } }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8
                        Text {
                            Layout.preferredWidth: 16
                            horizontalAlignment: Text.AlignHCenter
                            text: "󰖲"
                            color: Theme.accent
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }
                        Text {
                            text: "Focus window"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                        Item { Layout.fillWidth: true }
                    }
                    MouseArea {
                        id: focusCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onEntered: ctxMenu.prioOpen = false
                        onClicked: { view.tm.focusSelectedWindow(ctxMenu.targetKey); ctxMenu.close(); }
                    }
                }

                // Suspend / Resume
                Rectangle {
                    visible: ctxMenu.targetPid > 0
                    Layout.fillWidth: true
                    height: 28
                    radius: 7
                    color: suspCtxMouse.containsMouse ? "#22f9e2af" : "transparent"
                    Behavior on color { ColorAnimation { duration: 90 } }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8
                        Text {
                            Layout.preferredWidth: 16
                            horizontalAlignment: Text.AlignHCenter
                            text: ctxMenu.targetState === "T" ? "󰐊" : "󰏤"
                            color: Theme.yellow
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }
                        Text {
                            text: ctxMenu.targetState === "T" ? "Resume process" : "Suspend process"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                        Item { Layout.fillWidth: true }
                    }
                    MouseArea {
                        id: suspCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onEntered: ctxMenu.prioOpen = false
                        onClicked: { view.tm.toggleSuspendPid(ctxMenu.targetPid, ctxMenu.targetState === "T"); ctxMenu.close(); }
                    }
                }

                // Efficiency mode (nice 19 + ionice idle)
                Rectangle {
                    visible: ctxMenu.targetPid > 0
                    Layout.fillWidth: true
                    height: 28
                    radius: 7
                    color: effCtxMouse.containsMouse ? "#22a6e3a1" : "transparent"
                    Behavior on color { ColorAnimation { duration: 90 } }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8
                        Text {
                            Layout.preferredWidth: 16
                            horizontalAlignment: Text.AlignHCenter
                            text: "󰌪"
                            color: Theme.green
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }
                        Text {
                            text: "Efficiency mode"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            implicitWidth: idleTag.implicitWidth + 8
                            implicitHeight: 16
                            radius: 4
                            color: "#18a6e3a1"
                            Text {
                                id: idleTag
                                anchors.centerIn: parent
                                text: "IDLE"
                                color: Theme.green
                                font.family: Theme.fontIcon
                                font.pixelSize: 8
                                font.weight: Font.Bold
                            }
                        }
                    }
                    MouseArea {
                        id: effCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onEntered: ctxMenu.prioOpen = false
                        onClicked: { view.tm.setEfficiencyMode(ctxMenu.targetPid); ctxMenu.close(); }
                    }
                }

                // Priority submenu trigger
                Rectangle {
                    id: prioTrigger
                    visible: ctxMenu.targetPid > 0
                    Layout.fillWidth: true
                    height: 28
                    radius: 7
                    color: (prioCtxMouse.containsMouse || ctxMenu.prioOpen) ? "#24cba6f7" : "transparent"
                    Behavior on color { ColorAnimation { duration: 90 } }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8
                        Text {
                            Layout.preferredWidth: 16
                            horizontalAlignment: Text.AlignHCenter
                            text: "󰓅"
                            color: "#cba6f7"
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }
                        Text {
                            text: "Priority"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: "›"
                            color: ctxMenu.prioOpen ? "#cba6f7" : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            font.weight: Font.Bold
                        }
                    }
                    MouseArea {
                        id: prioCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onEntered: ctxMenu.prioOpen = true
                        onClicked: ctxMenu.prioOpen = !ctxMenu.prioOpen
                    }
                }

                Rectangle {
                    visible: ctxMenu.targetPid > 0
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    Layout.bottomMargin: 2
                    height: 1
                    color: "#16ffffff"
                }

                // End task (SIGTERM — 2-click confirmation)
                Rectangle {
                    visible: ctxMenu.targetPid > 1
                    Layout.fillWidth: true
                    height: 28
                    radius: 7
                    color: (endCtxMouse.containsMouse || ctxMenu.confirmAction === "term") ? "#28f38ba8" : "transparent"
                    Behavior on color { ColorAnimation { duration: 90 } }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8
                        Text {
                            Layout.preferredWidth: 16
                            horizontalAlignment: Text.AlignHCenter
                            text: "󰅖"
                            color: Theme.red
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }
                        Text {
                            text: ctxMenu.confirmAction === "term" ? "Click again to end task" : "End task"
                            color: (endCtxMouse.containsMouse || ctxMenu.confirmAction === "term") ? Theme.red : Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            implicitWidth: termTag.implicitWidth + 8
                            implicitHeight: 16
                            radius: 4
                            color: (endCtxMouse.containsMouse || ctxMenu.confirmAction === "term") ? "#28f38ba8" : "#12ffffff"
                            Text {
                                id: termTag
                                anchors.centerIn: parent
                                text: ctxMenu.confirmAction === "term" ? "CONFIRM" : "TERM"
                                color: (endCtxMouse.containsMouse || ctxMenu.confirmAction === "term") ? Theme.red : Theme.textMuted
                                font.family: Theme.fontIcon
                                font.pixelSize: 8
                            }
                        }
                    }
                    MouseArea {
                        id: endCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onEntered: ctxMenu.prioOpen = false
                        onClicked: {
                            if (ctxMenu.confirmAction !== "term") {
                                ctxMenu.confirmAction = "term";
                                return;
                            }
                            view.tm.endTaskImmediate(ctxMenu.targetPid, "TERM");
                            ctxMenu.close();
                        }
                    }
                }

                // End process tree (SIGKILL — 2-click confirmation)
                Rectangle {
                    visible: ctxMenu.targetPid > 1
                    Layout.fillWidth: true
                    height: 28
                    radius: 7
                    color: (treeCtxMouse.containsMouse || ctxMenu.confirmAction === "kill") ? "#34f38ba8" : "transparent"
                    Behavior on color { ColorAnimation { duration: 90 } }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8
                        Text {
                            Layout.preferredWidth: 16
                            horizontalAlignment: Text.AlignHCenter
                            text: "󰚃"
                            color: Theme.red
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }
                        Text {
                            text: ctxMenu.confirmAction === "kill" ? "Click again to force kill" : "End process tree"
                            color: (treeCtxMouse.containsMouse || ctxMenu.confirmAction === "kill") ? Theme.red : Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            implicitWidth: killTag.implicitWidth + 8
                            implicitHeight: 16
                            radius: 4
                            color: (treeCtxMouse.containsMouse || ctxMenu.confirmAction === "kill") ? "#32f38ba8" : "#12ffffff"
                            Text {
                                id: killTag
                                anchors.centerIn: parent
                                text: ctxMenu.confirmAction === "kill" ? "CONFIRM" : "KILL"
                                color: (treeCtxMouse.containsMouse || ctxMenu.confirmAction === "kill") ? Theme.red : Theme.textMuted
                                font.family: Theme.fontIcon
                                font.pixelSize: 8
                            }
                        }
                    }
                    MouseArea {
                        id: treeCtxMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onEntered: ctxMenu.prioOpen = false
                        onClicked: {
                            if (ctxMenu.confirmAction !== "kill") {
                                ctxMenu.confirmAction = "kill";
                                return;
                            }
                            const pids = view.tm.appTreePids[ctxMenu.targetKey];
                            if (Array.isArray(pids) && pids.length > 0) view.tm.endTreeImmediate(pids);
                            else view.tm.endTaskImmediate(ctxMenu.targetPid, "KILL");
                            ctxMenu.close();
                        }
                    }
                }
            }
        }

        // Priority Submenu (positioned in ctxLayer so it clamps cleanly inside view)
        Rectangle {
            id: prioSubMenu
            visible: ctxMenu.visible && ctxMenu.prioOpen && ctxMenu.targetPid > 0
            z: 101
            width: 170
            height: prioCol.implicitHeight + 12
            radius: 12
            color: "#d1484850"

            x: (ctxMenu.x + ctxMenu.width + 6 + width <= view.width - 8)
                ? (ctxMenu.x + ctxMenu.width + 6)
                : Math.max(8, ctxMenu.x - width - 6)
            y: Math.max(8, Math.min(view.height - implicitHeight - 8, ctxMenu.y + prioTrigger.y))

            ColumnLayout {
                id: prioCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 2

                Repeater {
                    model: [
                        { label: "High",         nice: "-10", val: -10, dot: "#f38ba8" },
                        { label: "Above normal", nice: "-5",  val: -5,  dot: "#fab387" },
                        { label: "Normal",       nice: "0",   val: 0,   dot: "#89b4fa" },
                        { label: "Below normal", nice: "+5",  val: 5,   dot: "#94e2d5" },
                        { label: "Low",          nice: "+15", val: 15,  dot: "#a6adc8" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        height: 26
                        radius: 7
                        color: pItemMouse.containsMouse ? "#24cba6f7" : "transparent"
                        Behavior on color { ColorAnimation { duration: 90 } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 8

                            Rectangle {
                                width: 6
                                height: 6
                                radius: 3
                                color: modelData.dot
                            }

                            Text {
                                text: modelData.label
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Medium
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitWidth: niceBadge.implicitWidth + 8
                                implicitHeight: 16
                                radius: 4
                                color: "#14ffffff"
                                Text {
                                    id: niceBadge
                                    anchors.centerIn: parent
                                    text: modelData.nice
                                    color: Theme.textSubtext0
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 8
                                }
                            }
                        }

                        MouseArea {
                            id: pItemMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: { view.tm.setProcessNice(ctxMenu.targetPid, modelData.val); ctxMenu.close(); }
                        }
                    }
                }
            }
        }
    }
}
