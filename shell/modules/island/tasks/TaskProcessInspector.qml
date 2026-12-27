import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Inspector 2.0: Deep per-process inspection pane (Info + Threads, Open Files, Ports, CPU Core Affinity).
// Replaces TaskSystemInfoPane when a process row is selected in TaskProcessesView.
Rectangle {
    id: insp

    required property var tm

    readonly property var info: insp.tm.selectedRowInfo || ({})
    readonly property int pid: Number(info.pid || 0)
    readonly property var details: (insp.tm.procDetails && Number(insp.tm.procDetails.pid || 0) === insp.pid)
        ? insp.tm.procDetails
        : ({})
    readonly property int cpuCount: Math.max(1, Number(details.cpuCount || 1))
    readonly property string anomaly: String(info.anomaly || "")

    property string tab: "info" // "info" | "files" | "ports" | "cores"
    property var selectedCores: []

    function syncSelectedCores() {
        const aff = insp.details.affinity;
        if (Array.isArray(aff)) {
            insp.selectedCores = aff.slice();
        } else {
            insp.selectedCores = [];
        }
    }

    function toggleCore(c) {
        const list = insp.selectedCores.slice();
        const idx = list.indexOf(c);
        if (idx >= 0) {
            if (list.length > 1) list.splice(idx, 1);
        } else {
            list.push(c);
        }
        list.sort((a, b) => a - b);
        insp.selectedCores = list;
    }

    function setPresetCores(mode) {
        const out = [];
        for (let i = 0; i < insp.cpuCount; i++) {
            if (mode === "all") out.push(i);
            else if (mode === "even" && i % 2 === 0) out.push(i);
            else if (mode === "half" && i < Math.max(1, Math.floor(insp.cpuCount / 2))) out.push(i);
        }
        insp.selectedCores = out;
    }

    onDetailsChanged: insp.syncSelectedCores()
    onPidChanged: {
        insp.tab = "info";
        insp.syncSelectedCores();
    }

    Layout.preferredWidth: 262
    Layout.fillHeight: true
    radius: 11
    color: Theme.surfaceCard
    border.width: 1
    border.color: Theme.surfaceBorderSubtle
    clip: true

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 7

        // Header
        RowLayout {
            Layout.fillWidth: true
            spacing: 5

            Rectangle {
                implicitWidth: pcBackTxt.implicitWidth + 10
                implicitHeight: 20
                radius: 5
                color: pcBackMouse.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.08)
                Text {
                    id: pcBackTxt
                    anchors.centerIn: parent
                    text: "← PC"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Medium
                }
                MouseArea {
                    id: pcBackMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: insp.tm.clearSelection()
                }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                width: 22
                height: 20
                radius: 5
                color: refMouse.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.08)
                Text {
                    anchors.centerIn: parent
                    text: "↻"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
                MouseArea {
                    id: refMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (insp.pid > 0) TaskMonitor.fetchProcDetails(insp.pid)
                }
            }
        }

        // Identity
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                spacing: 5

                Text {
                    Layout.fillWidth: true
                    text: String(insp.info.name || "Process")
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Rectangle {
                    visible: insp.anomaly.length > 0
                    implicitWidth: aTxt.implicitWidth + 8
                    implicitHeight: 15
                    radius: 4
                    color: insp.anomaly === "HOT"
                        ? Theme.alpha(Theme.red, 0.22)
                        : (insp.anomaly === "LEAK" ? Theme.alpha(Theme.yellow, 0.22) : Theme.alpha(Theme.peach, 0.22))
                    Text {
                        id: aTxt
                        anchors.centerIn: parent
                        text: insp.anomaly
                        color: insp.anomaly === "HOT" ? Theme.red : (insp.anomaly === "LEAK" ? Theme.yellow : Theme.peach)
                        font.family: Theme.fontUI
                        font.pixelSize: 8
                        font.weight: Font.Bold
                    }
                }
            }

            Text {
                text: "PID " + insp.pid
                    + (insp.details.ppid ? (" · PPID " + insp.details.ppid) : "")
                    + (insp.details.totalThreads ? (" · " + insp.details.totalThreads + "T") : "")
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
            }
        }

        // 4 sub-tabs
        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            Repeater {
                model: [
                    { id: "info",  label: "Info" },
                    { id: "files", label: "Files" },
                    { id: "ports", label: "Ports" },
                    { id: "cores", label: "Cores" }
                ]

                delegate: Rectangle {
                    id: subBtn
                    required property var modelData
                    readonly property bool active: insp.tab === modelData.id

                    Layout.fillWidth: true
                    implicitHeight: 22
                    radius: 6
                    color: subBtn.active ? Theme.islandPill : (sm.containsMouse ? Theme.glassPillHover : Theme.alpha(Theme.textWhite, 0.04))

                    Text {
                        anchors.centerIn: parent
                        text: modelData.label
                        color: subBtn.active ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: subBtn.active ? Font.DemiBold : Font.Medium
                    }

                    MouseArea {
                        id: sm
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: insp.tab = modelData.id
                    }
                }
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.surfaceBorderSubtle }

        // 1. Info & Threads
        Flickable {
            visible: insp.tab === "info"
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentHeight: infoCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: infoCol
                width: parent.width
                spacing: 6

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    rowSpacing: 4
                    columnSpacing: 6

                    Repeater {
                        model: [
                            { l: "STATE", v: String(insp.details.state || insp.info.state || "—").split(" ")[0] },
                            { l: "OPEN FDS", v: String(insp.details.totalFds !== undefined ? insp.details.totalFds : "—") },
                            { l: "RSS", v: insp.tm.formatRam(insp.details.rssKb || insp.info.rssKb || 0) },
                            { l: "SWAP", v: insp.tm.formatRam(insp.details.swapKb || 0) }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 34
                            radius: 6
                            color: Theme.alpha(Theme.textWhite, 0.05)
                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 1
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.l; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 7; font.weight: Font.Bold }
                                Text { Layout.alignment: Qt.AlignHCenter; text: modelData.v; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }

                ColumnLayout {
                    visible: !!(insp.details.exe && insp.details.exe.length > 0)
                    Layout.fillWidth: true
                    spacing: 1
                    Text { text: "BINARY"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 7; font.weight: Font.Bold }
                    Text { Layout.fillWidth: true; text: String(insp.details.exe || ""); color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 8; elide: Text.ElideMiddle }
                }

                ColumnLayout {
                    visible: !!(insp.details.cwd && insp.details.cwd.length > 0)
                    Layout.fillWidth: true
                    spacing: 1
                    Text { text: "CWD"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 7; font.weight: Font.Bold }
                    Text { Layout.fillWidth: true; text: String(insp.details.cwd || ""); color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 8; elide: Text.ElideMiddle }
                }

                Text {
                    text: "TOP THREADS (" + (insp.details.totalThreads || 0) + ")"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 8
                    font.weight: Font.Bold
                    Layout.topMargin: 2
                }

                Repeater {
                    model: Array.isArray(insp.details.threads) ? insp.details.threads.slice(0, 18) : []
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 21
                        radius: 4
                        color: Theme.alpha(Theme.textWhite, 0.04)
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: 4
                            Text { text: String(modelData.tid); color: Theme.textDim; font.family: Theme.fontUI; font.pixelSize: 8 }
                            Text { Layout.fillWidth: true; text: String(modelData.name || ""); color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 9; elide: Text.ElideRight }
                            Text { text: String(modelData.state || ""); color: modelData.state === "R" ? Theme.green : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                        }
                    }
                }
            }
        }

        // 2. Open Files (/proc/<pid>/fd)
        ListView {
            visible: insp.tab === "files"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            spacing: 3
            model: Array.isArray(insp.details.fds) ? insp.details.fds : []

            delegate: Rectangle {
                required property var modelData
                width: ListView.view.width
                implicitHeight: 24
                radius: 5
                color: Theme.alpha(Theme.textWhite, 0.04)
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    spacing: 5
                    Text { text: String(modelData.fd); color: Theme.textDim; font.family: Theme.fontUI; font.pixelSize: 8; Layout.preferredWidth: 20 }
                    Text {
                        text: String(modelData.kind || "file").toUpperCase()
                        color: modelData.kind === "socket" ? Theme.green : (modelData.kind === "pipe" ? Theme.yellow : Theme.accent)
                        font.family: Theme.fontUI
                        font.pixelSize: 7
                        font.weight: Font.Bold
                        Layout.preferredWidth: 34
                    }
                    Text { Layout.fillWidth: true; text: String(modelData.target || ""); color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 8; elide: Text.ElideMiddle }
                }
            }
        }

        // 3. Ports
        Item {
            visible: insp.tab === "ports"
            Layout.fillWidth: true
            Layout.fillHeight: true

            Text {
                visible: !Array.isArray(insp.details.ports) || insp.details.ports.length === 0
                anchors.centerIn: parent
                text: "No sockets owned by PID " + insp.pid
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
            }

            ListView {
                anchors.fill: parent
                visible: Array.isArray(insp.details.ports) && insp.details.ports.length > 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                spacing: 4
                model: Array.isArray(insp.details.ports) ? insp.details.ports : []

                delegate: Rectangle {
                    required property var modelData
                    width: ListView.view.width
                    implicitHeight: 34
                    radius: 6
                    color: Theme.alpha(Theme.textWhite, 0.045)
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 6
                        spacing: 1
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Text { text: String(modelData.proto || ""); color: Theme.accent; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Text { text: String(modelData.state || ""); color: modelData.state === "LISTEN" ? Theme.green : Theme.yellow; font.family: Theme.fontUI; font.pixelSize: 8; font.weight: Font.Bold }
                            Item { Layout.fillWidth: true }
                            Text { text: modelData.port > 0 ? (":" + modelData.port) : ""; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                        }
                        Text { Layout.fillWidth: true; text: String(modelData.local || "") + " → " + String(modelData.remote || ""); color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 8; elide: Text.ElideRight }
                    }
                }
            }
        }

        // 4. CPU Core Affinity
        ColumnLayout {
            visible: insp.tab === "cores"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 7

            Text {
                text: "PIN TO CPU CORES (" + insp.selectedCores.length + "/" + insp.cpuCount + ")"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 8
                font.weight: Font.Bold
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                Repeater {
                    model: [
                        { id: "all",  label: "All" },
                        { id: "even", label: "Even" },
                        { id: "half", label: "Half" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 20
                        radius: 5
                        color: pm.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textWhite, 0.06)
                        Text { anchors.centerIn: parent; text: modelData.label; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 9 }
                        MouseArea { id: pm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: insp.setPresetCores(modelData.id) }
                    }
                }
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 4
                rowSpacing: 5
                columnSpacing: 5

                Repeater {
                    model: insp.cpuCount
                    delegate: Rectangle {
                        id: coreCell
                        required property int index
                        readonly property bool picked: insp.selectedCores.indexOf(coreCell.index) >= 0

                        Layout.fillWidth: true
                        implicitHeight: 26
                        radius: 6
                        color: coreCell.picked ? Theme.alpha(Theme.accent, 0.24) : Theme.alpha(Theme.textWhite, 0.05)
                        border.width: coreCell.picked ? 1 : 0
                        border.color: Theme.accent

                        Text {
                            anchors.centerIn: parent
                            text: "C" + coreCell.index
                            color: coreCell.picked ? Theme.textPrimary : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: coreCell.picked ? Font.Bold : Font.Normal
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: insp.toggleCore(coreCell.index)
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }

            Text {
                visible: TaskMonitor.extraStatusMsg.length > 0
                Layout.fillWidth: true
                text: TaskMonitor.extraStatusMsg
                color: Theme.green
                font.family: Theme.fontUI
                font.pixelSize: 8
                wrapMode: Text.WordWrap
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 26
                radius: 7
                enabled: insp.pid > 1 && insp.selectedCores.length > 0
                color: applyMouse.containsMouse ? Theme.alpha(Theme.accent, 0.36) : Theme.alpha(Theme.accent, 0.24)
                border.width: 1
                border.color: Theme.accent

                Text {
                    anchors.centerIn: parent
                    text: "Apply Affinity"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: applyMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: TaskMonitor.setProcessAffinity(insp.pid, insp.selectedCores)
                }
            }
        }
    }
}
