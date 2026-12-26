import QtQuick
import QtQuick.Layouts
import "../../../config"

// Lazy On-Demand Views: Services (systemd), Connections (TCP/UDP sockets), Startup (Hyprland + systemd + XDG)
Item {
    id: extra

    required property var tm
    required property string mode // "services" | "connections" | "startup"

    // Local filters
    property string connFilter: "all"   // "all" | "listen" | "estab"
    property string svcFilter: "all"    // "all" | "active" | "failed"

    readonly property var filteredServices: {
        const q = (extra.tm.filterText || "").trim().toLowerCase();
        const src = extra.tm.servicesItems || [];
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const it = src[i];
            if (!it) continue;
            if (extra.svcFilter === "active" && it.active !== "active") continue;
            if (extra.svcFilter === "failed" && it.active !== "failed") continue;
            if (q && (it.unit + " " + it.desc + " " + it.active).toLowerCase().indexOf(q) === -1) continue;
            out.push(it);
        }
        return out;
    }

    readonly property var filteredConnections: {
        const q = (extra.tm.filterText || "").trim().toLowerCase();
        const src = extra.tm.connectionsItems || [];
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const it = src[i];
            if (!it) continue;
            if (extra.connFilter === "listen" && it.state !== "LISTEN") continue;
            if (extra.connFilter === "estab" && it.state !== "ESTAB") continue;
            if (q && (it.local + " " + it.remote + " " + it.proc + " " + String(it.pid) + " " + it.proto).toLowerCase().indexOf(q) === -1) continue;
            out.push(it);
        }
        return out;
    }

    readonly property var filteredStartup: {
        const q = (extra.tm.filterText || "").trim().toLowerCase();
        const src = extra.tm.startupItems || [];
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const it = src[i];
            if (!it) continue;
            if (q && (it.name + " " + it.detail + " " + it.source).toLowerCase().indexOf(q) === -1) continue;
            out.push(it);
        }
        return out;
    }

    // SERVICES
    Rectangle {
        visible: extra.mode === "services"
        anchors.fill: parent
        radius: 11
        color: Theme.surfaceCard
        border.width: 1
        border.color: "#16ffffff"
        clip: true

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            // Toolbar
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                Layout.minimumHeight: 38
                Layout.preferredHeight: 38
                Layout.maximumHeight: 38
                spacing: 6

                Item { width: 6; height: 1 }

                // Scope toggle: User | System
                Repeater {
                    model: [{ id: "user", label: "User" }, { id: "system", label: "System" }]
                    delegate: Rectangle {
                        id: scPill
                        required property var modelData
                        readonly property bool active: extra.tm.serviceScope === modelData.id
                        implicitWidth: scTxt.implicitWidth + 16
                        implicitHeight: 23
                        radius: 6
                        color: scPill.active ? "#2affffff" : "#12ffffff"
                        Text { id: scTxt; anchors.centerIn: parent; text: modelData.label; color: scPill.active ? Theme.textPrimary : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: scPill.active ? Font.DemiBold : Font.Normal }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: { extra.tm.serviceScope = modelData.id; extra.tm.fetchServices(); }
                        }
                    }
                }

                Rectangle { width: 1; height: 16; color: "#22ffffff" }

                Repeater {
                    model: [{ id: "all", label: "All" }, { id: "active", label: "Running" }, { id: "failed", label: "Failed" }]
                    delegate: Rectangle {
                        id: sfPill
                        required property var modelData
                        readonly property bool active: extra.svcFilter === modelData.id
                        implicitWidth: sfTxt.implicitWidth + 14
                        implicitHeight: 23
                        radius: 6
                        color: sfPill.active ? "#2289b4fa" : "transparent"
                        Text { id: sfTxt; anchors.centerIn: parent; text: modelData.label; color: sfPill.active ? "#89b4fa" : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 10 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: extra.svcFilter = modelData.id }
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: extra.tm.extraStatusMsg.length > 0
                    text: extra.tm.extraStatusMsg
                    color: Theme.yellow
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }

                Rectangle {
                    implicitWidth: srTxt.implicitWidth + 14
                    implicitHeight: 23
                    radius: 6
                    color: srMouse.containsMouse ? "#26ffffff" : "#14ffffff"
                    Text { id: srTxt; anchors.centerIn: parent; text: "↻ Refresh"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10 }
                    MouseArea { id: srMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: extra.tm.fetchServices() }
                }

                Item { width: 6; height: 1 }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: "#18ffffff" }

            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: extra.filteredServices

                delegate: Rectangle {
                    id: svcRow
                    required property var modelData
                    readonly property color stCol: modelData.active === "active" ? "#a6e3a1" : (modelData.active === "failed" ? "#f38ba8" : Theme.textMuted)
                    width: ListView.view.width
                    height: 36
                    color: svMouse.containsMouse ? "#12ffffff" : "transparent"

                    MouseArea { id: svMouse; anchors.fill: parent; hoverEnabled: true }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 8

                        Rectangle { width: 7; height: 7; radius: 3.5; color: svcRow.stCol }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Text { Layout.fillWidth: true; text: modelData.name; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium; elide: Text.ElideRight }
                            Text { Layout.fillWidth: true; text: modelData.desc || modelData.unit; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; elide: Text.ElideRight }
                        }

                        Text { Layout.preferredWidth: 50; horizontalAlignment: Text.AlignRight; text: modelData.pid > 0 ? String(modelData.pid) : ""; color: Theme.textMuted; font.family: Theme.fontIcon; font.pixelSize: 10 }
                        Text { Layout.preferredWidth: 62; horizontalAlignment: Text.AlignRight; text: modelData.memKb > 0 ? extra.tm.formatRam(modelData.memKb) : ""; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10 }

                        Rectangle {
                            implicitWidth: stT.implicitWidth + 10
                            implicitHeight: 18
                            radius: 5
                            color: modelData.active === "active" ? "#1ea6e3a1" : (modelData.active === "failed" ? "#28f38ba8" : "#14ffffff")
                            Text { id: stT; anchors.centerIn: parent; text: modelData.active; color: svcRow.stCol; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                        }

                        // Action buttons for --user services only (safe, no sudo required)
                        Row {
                            visible: extra.tm.serviceScope === "user"
                            spacing: 4

                            Rectangle {
                                visible: modelData.active !== "active"
                                width: 42; height: 22; radius: 5
                                color: sStartM.containsMouse ? "#40a6e3a1" : "#22a6e3a1"
                                Text { anchors.centerIn: parent; text: "Start"; color: "#a6e3a1"; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                                MouseArea { id: sStartM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: extra.tm.runServiceAction("start", modelData.unit) }
                            }
                            Rectangle {
                                visible: modelData.active === "active"
                                width: 48; height: 22; radius: 5
                                color: sRestM.containsMouse ? "#3589b4fa" : "#1e89b4fa"
                                Text { anchors.centerIn: parent; text: "Restart"; color: "#89b4fa"; font.family: Theme.fontUI; font.pixelSize: 9 }
                                MouseArea { id: sRestM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: extra.tm.runServiceAction("restart", modelData.unit) }
                            }
                            Rectangle {
                                visible: modelData.active === "active"
                                width: 38; height: 22; radius: 5
                                color: sStopM.containsMouse ? "#40f38ba8" : "#22f38ba8"
                                Text { anchors.centerIn: parent; text: "Stop"; color: "#f38ba8"; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                                MouseArea { id: sStopM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: extra.tm.runServiceAction("stop", modelData.unit) }
                            }
                        }
                    }
                }
            }
        }
    }

    // CONNECTIONS
    Rectangle {
        visible: extra.mode === "connections"
        anchors.fill: parent
        radius: 11
        color: Theme.surfaceCard
        border.width: 1
        border.color: "#16ffffff"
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
                    model: [{ id: "all", label: "All" }, { id: "listen", label: "Listening" }, { id: "estab", label: "Active" }]
                    delegate: Rectangle {
                        id: cfPill
                        required property var modelData
                        readonly property bool active: extra.connFilter === modelData.id
                        implicitWidth: cfTxt.implicitWidth + 16
                        implicitHeight: 23
                        radius: 6
                        color: cfPill.active ? "#22a6e3a1" : "#12ffffff"
                        Text { id: cfTxt; anchors.centerIn: parent; text: modelData.label; color: cfPill.active ? "#a6e3a1" : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: cfPill.active ? Font.DemiBold : Font.Normal }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: extra.connFilter = modelData.id }
                    }
                }
                Item { Layout.fillWidth: true }
                Text { text: extra.filteredConnections.length + " sockets"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 10 }
                Rectangle {
                    implicitWidth: crTxt.implicitWidth + 14
                    implicitHeight: 23
                    radius: 6
                    color: crMouse.containsMouse ? "#26ffffff" : "#14ffffff"
                    Text { id: crTxt; anchors.centerIn: parent; text: "↻ Refresh"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10 }
                    MouseArea { id: crMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: extra.tm.fetchConnections() }
                }
                Item { width: 6; height: 1 }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: "#18ffffff" }

            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: extra.filteredConnections

                delegate: Rectangle {
                    id: connRow
                    required property var modelData
                    readonly property string kKey: "conn:" + modelData.pid + ":" + modelData.local
                    readonly property bool armed: extra.tm.confirmKillKey === kKey
                    width: ListView.view.width
                    height: 31
                    color: cnMouse.containsMouse ? "#12ffffff" : "transparent"

                    MouseArea { id: cnMouse; anchors.fill: parent; hoverEnabled: true }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 8

                        Rectangle {
                            Layout.preferredWidth: 38
                            implicitHeight: 18
                            radius: 4
                            color: modelData.proto === "TCP" ? "#2089b4fa" : "#20cba6f7"
                            Text { anchors.centerIn: parent; text: modelData.proto; color: modelData.proto === "TCP" ? "#89b4fa" : "#cba6f7"; font.family: Theme.fontIcon; font.pixelSize: 9; font.weight: Font.Bold }
                        }

                        Rectangle {
                            Layout.preferredWidth: 64
                            implicitHeight: 18
                            radius: 4
                            color: modelData.state === "LISTEN" ? "#20f9e2af" : (modelData.state === "ESTAB" ? "#20a6e3a1" : "#14ffffff")
                            Text {
                                anchors.centerIn: parent
                                text: modelData.state
                                color: modelData.state === "LISTEN" ? "#f9e2af" : (modelData.state === "ESTAB" ? "#a6e3a1" : Theme.textMuted)
                                font.family: Theme.fontUI
                                font.pixelSize: 8
                                font.weight: Font.Bold
                            }
                        }

                        Text { Layout.preferredWidth: 190; text: modelData.local; color: Theme.textPrimary; font.family: Theme.fontIcon; font.pixelSize: 10; elide: Text.ElideMiddle }
                        Text { Layout.fillWidth: true; text: modelData.remote; color: Theme.textSecondary; font.family: Theme.fontIcon; font.pixelSize: 10; elide: Text.ElideMiddle }
                        Text { Layout.preferredWidth: 150; horizontalAlignment: Text.AlignRight; text: modelData.proc + (modelData.pid > 0 ? (" · " + modelData.pid) : ""); color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 10; elide: Text.ElideRight }

                        Rectangle {
                            visible: modelData.pid > 1
                            Layout.preferredWidth: 52
                            implicitHeight: 20
                            radius: 5
                            color: connRow.armed ? "#50f38ba8" : (ckMouse.containsMouse ? "#35f38ba8" : "#18f38ba8")
                            Text { anchors.centerIn: parent; text: connRow.armed ? "Confirm" : "Kill"; color: "#f38ba8"; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                            MouseArea {
                                id: ckMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: extra.tm.requestKill("conn:" + modelData.pid + ":" + modelData.local, modelData.pid, "TERM")
                            }
                        }
                        Item { visible: modelData.pid <= 1; Layout.preferredWidth: 52; height: 1 }
                    }
                }
            }
        }
    }

    // STARTUP
    Rectangle {
        visible: extra.mode === "startup"
        anchors.fill: parent
        radius: 11
        color: Theme.surfaceCard
        border.width: 1
        border.color: "#16ffffff"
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
                spacing: 8

                Item { width: 6; height: 1 }
                Text { text: "Hyprland autostart · systemd --user · XDG entries"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.Medium }
                Item { Layout.fillWidth: true }
                Text { text: extra.filteredStartup.length + " entries"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 10 }
                Rectangle {
                    implicitWidth: stR.implicitWidth + 14
                    implicitHeight: 23
                    radius: 6
                    color: stRM.containsMouse ? "#26ffffff" : "#14ffffff"
                    Text { id: stR; anchors.centerIn: parent; text: "↻ Refresh"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10 }
                    MouseArea { id: stRM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: extra.tm.fetchStartup() }
                }
                Item { width: 6; height: 1 }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: "#18ffffff" }

            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: extra.filteredStartup

                delegate: Rectangle {
                    required property var modelData
                    width: ListView.view.width
                    height: 38
                    color: suMouse.containsMouse ? "#12ffffff" : "transparent"

                    MouseArea { id: suMouse; anchors.fill: parent; hoverEnabled: true }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10

                        Rectangle {
                            width: 7
                            height: 7
                            radius: 3.5
                            color: modelData.enabled ? "#a6e3a1" : Theme.textMuted
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Text { Layout.fillWidth: true; text: modelData.name; color: modelData.enabled ? Theme.textPrimary : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium; elide: Text.ElideRight }
                            Text { Layout.fillWidth: true; text: modelData.detail; color: Theme.textMuted; font.family: Theme.fontIcon; font.pixelSize: 9; elide: Text.ElideMiddle }
                        }

                        Rectangle {
                            implicitWidth: srcT.implicitWidth + 10
                            implicitHeight: 18
                            radius: 5
                            color: modelData.source === "Hyprland" ? "#2289b4fa" : (modelData.source === "systemd --user" ? "#22cba6f7" : "#18ffffff")
                            Text {
                                id: srcT
                                anchors.centerIn: parent
                                text: modelData.source
                                color: modelData.source === "Hyprland" ? "#89b4fa" : (modelData.source === "systemd --user" ? "#cba6f7" : Theme.textSecondary)
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: Font.Medium
                            }
                        }

                        Rectangle {
                            visible: !!modelData.toggleable
                            implicitWidth: tgT.implicitWidth + 12
                            implicitHeight: 22
                            radius: 6
                            color: tgM.containsMouse ? "#35f38ba8" : "#1ef38ba8"
                            Text { id: tgT; anchors.centerIn: parent; text: "Disable"; color: "#f38ba8"; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                            MouseArea {
                                id: tgM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: extra.tm.runServiceAction("disable", modelData.unit)
                            }
                        }
                        Text {
                            visible: !modelData.toggleable
                            Layout.preferredWidth: 52
                            horizontalAlignment: Text.AlignRight
                            text: modelData.enabled ? "Enabled" : "Off"
                            color: modelData.enabled ? "#a6e3a1" : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                        }
                    }
                }
            }
        }
    }
}
