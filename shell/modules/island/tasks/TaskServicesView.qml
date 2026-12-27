import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Lazy systemd Services view (User | System).
// Shows Start/Restart/Stop actions strictly when TaskMonitor.loadedServiceScope === "user".
Rectangle {
    id: view

    required property var tm
    property string svcFilter: "all" // "all" | "active" | "failed"

    readonly property var filteredServices: {
        const q = (view.tm.filterText || "").trim().toLowerCase();
        const src = TaskMonitor.servicesItems || [];
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const it = src[i];
            if (!it) continue;
            if (view.svcFilter === "active" && it.active !== "active") continue;
            if (view.svcFilter === "failed" && it.active !== "failed") continue;
            if (q && (it.unit + " " + it.desc + " " + it.active).toLowerCase().indexOf(q) === -1) continue;
            out.push(it);
        }
        return out;
    }

    radius: 11
    color: Theme.surfaceCard
    border.width: 1
    border.color: Theme.surfaceBorderSubtle
    clip: true

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.minimumHeight: 38
            Layout.preferredHeight: 38
            Layout.maximumHeight: 38
            spacing: 6

            Item { width: 6; height: 1 }

            Repeater {
                model: [{ id: "user", label: "User" }, { id: "system", label: "System" }]
                delegate: Rectangle {
                    id: scPill
                    required property var modelData
                    readonly property bool active: TaskMonitor.serviceScope === modelData.id
                    implicitWidth: scTxt.implicitWidth + 16
                    implicitHeight: 23
                    radius: 6
                    color: scPill.active ? Theme.alpha(Theme.textWhite, 0.16) : Theme.alpha(Theme.textWhite, 0.07)

                    Text {
                        id: scTxt
                        anchors.centerIn: parent
                        text: modelData.label
                        color: scPill.active ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: scPill.active ? Font.DemiBold : Font.Normal
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            TaskMonitor.serviceScope = modelData.id;
                            TaskMonitor.fetchServices();
                        }
                    }
                }
            }

            Rectangle { width: 1; height: 16; color: Theme.alpha(Theme.textWhite, 0.13) }

            Repeater {
                model: [{ id: "all", label: "All" }, { id: "active", label: "Running" }, { id: "failed", label: "Failed" }]
                delegate: Rectangle {
                    id: sfPill
                    required property var modelData
                    readonly property bool active: view.svcFilter === modelData.id
                    implicitWidth: sfTxt.implicitWidth + 14
                    implicitHeight: 23
                    radius: 6
                    color: sfPill.active ? Theme.accentTint : "transparent"

                    Text {
                        id: sfTxt
                        anchors.centerIn: parent
                        text: modelData.label
                        color: sfPill.active ? Theme.accent : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.svcFilter = modelData.id
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                visible: TaskMonitor.extraStatusMsg.length > 0
                text: TaskMonitor.extraStatusMsg
                color: Theme.yellow
                font.family: Theme.fontUI
                font.pixelSize: 9
            }

            Rectangle {
                implicitWidth: srTxt.implicitWidth + 14
                implicitHeight: 23
                radius: 6
                color: srMouse.containsMouse ? Theme.alpha(Theme.textWhite, 0.15) : Theme.surfaceCard

                Text {
                    id: srTxt
                    anchors.centerIn: parent
                    text: "↻ Refresh"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                }

                MouseArea {
                    id: srMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: TaskMonitor.fetchServices()
                }
            }

            Item { width: 6; height: 1 }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.surfaceChip }

        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: view.filteredServices

            delegate: Rectangle {
                id: svcRow
                required property var modelData
                readonly property color stCol: modelData.active === "active"
                    ? Theme.green
                    : (modelData.active === "failed" ? Theme.red : Theme.textMuted)
                width: ListView.view.width
                height: 36
                color: svMouse.containsMouse ? Theme.alpha(Theme.textWhite, 0.07) : "transparent"

                MouseArea { id: svMouse; anchors.fill: parent; hoverEnabled: true }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 8

                    Rectangle { width: 7; height: 7; radius: 4; color: svcRow.stCol }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text { Layout.fillWidth: true; text: modelData.name; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium; elide: Text.ElideRight }
                        Text { Layout.fillWidth: true; text: modelData.desc || modelData.unit; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; elide: Text.ElideRight }
                    }

                    Text { Layout.preferredWidth: 50; horizontalAlignment: Text.AlignRight; text: modelData.pid > 0 ? String(modelData.pid) : ""; color: Theme.textMuted; font.family: Theme.fontIcon; font.pixelSize: 10 }
                    Text { Layout.preferredWidth: 62; horizontalAlignment: Text.AlignRight; text: modelData.memKb > 0 ? view.tm.formatRam(modelData.memKb) : ""; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10 }

                    Rectangle {
                        implicitWidth: stT.implicitWidth + 10
                        implicitHeight: 18
                        radius: 5
                        color: modelData.active === "active"
                            ? Theme.alpha(Theme.green, 0.12)
                            : (modelData.active === "failed" ? Theme.dangerTint : Theme.surfaceCard)
                        Text { id: stT; anchors.centerIn: parent; text: modelData.active; color: svcRow.stCol; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                    }

                    // Show mutation buttons only for loaded user-scope units (no sudo required)
                    Row {
                        visible: TaskMonitor.loadedServiceScope === "user"
                        spacing: 4

                        Rectangle {
                            visible: modelData.active !== "active"
                            width: 42; height: 22; radius: 5
                            color: sStartM.containsMouse ? Theme.successTintHover : Theme.successTint
                            Text { anchors.centerIn: parent; text: "Start"; color: Theme.green; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                            MouseArea { id: sStartM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: TaskMonitor.runServiceAction("start", modelData.unit, "user") }
                        }

                        Rectangle {
                            visible: modelData.active === "active"
                            width: 48; height: 22; radius: 5
                            color: sRestM.containsMouse ? Theme.accentTintHover : Theme.accentTint
                            Text { anchors.centerIn: parent; text: "Restart"; color: Theme.accent; font.family: Theme.fontUI; font.pixelSize: 9 }
                            MouseArea { id: sRestM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: TaskMonitor.runServiceAction("restart", modelData.unit, "user") }
                        }

                        Rectangle {
                            visible: modelData.active === "active"
                            width: 38; height: 22; radius: 5
                            color: sStopM.containsMouse ? Theme.dangerTintHover : Theme.dangerTint
                            Text { anchors.centerIn: parent; text: "Stop"; color: Theme.red; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                            MouseArea { id: sStopM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: TaskMonitor.runServiceAction("stop", modelData.unit, "user") }
                        }
                    }
                }
            }
        }
    }
}
