import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Lazy TCP/UDP Connections view with 2-click Kill confirmation.
Rectangle {
    id: view

    required property var tm
    property string connFilter: "all" // "all" | "listen" | "estab"

    readonly property var filteredConnections: {
        const q = (view.tm.filterText || "").trim().toLowerCase();
        const src = TaskMonitor.connectionsItems || [];
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const it = src[i];
            if (!it) continue;
            if (view.connFilter === "listen" && it.state !== "LISTEN") continue;
            if (view.connFilter === "estab" && it.state !== "ESTAB") continue;
            if (q && (it.local + " " + it.remote + " " + it.proc + " " + String(it.pid) + " " + it.proto).toLowerCase().indexOf(q) === -1) continue;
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
                model: [{ id: "all", label: "All" }, { id: "listen", label: "Listening" }, { id: "estab", label: "Active" }]
                delegate: Rectangle {
                    id: cfPill
                    required property var modelData
                    readonly property bool active: view.connFilter === modelData.id
                    implicitWidth: cfTxt.implicitWidth + 16
                    implicitHeight: 23
                    radius: 6
                    color: cfPill.active ? Theme.successTint : Theme.alpha(Theme.textWhite, 0.07)

                    Text {
                        id: cfTxt
                        anchors.centerIn: parent
                        text: modelData.label
                        color: cfPill.active ? Theme.green : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: cfPill.active ? Font.DemiBold : Font.Normal
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.connFilter = modelData.id
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                text: view.filteredConnections.length + " sockets"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            Rectangle {
                implicitWidth: crTxt.implicitWidth + 14
                implicitHeight: 23
                radius: 6
                color: crMouse.containsMouse ? Theme.alpha(Theme.textWhite, 0.15) : Theme.surfaceCard

                Text {
                    id: crTxt
                    anchors.centerIn: parent
                    text: "↻ Refresh"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                }

                MouseArea {
                    id: crMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: TaskMonitor.fetchConnections()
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
            model: view.filteredConnections

            delegate: Rectangle {
                id: connRow
                required property var modelData
                readonly property string kKey: "conn:" + modelData.pid + ":" + modelData.local
                readonly property bool armed: view.tm.confirmKillKey === kKey

                width: ListView.view.width
                height: 31
                color: cnMouse.containsMouse ? Theme.alpha(Theme.textWhite, 0.07) : "transparent"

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
                        color: modelData.proto === "TCP" ? Theme.alpha(Theme.accent, 0.13) : Theme.alpha(Theme.mauve, 0.13)
                        Text {
                            anchors.centerIn: parent
                            text: modelData.proto
                            color: modelData.proto === "TCP" ? Theme.accent : Theme.mauve
                            font.family: Theme.fontIcon
                            font.pixelSize: 9
                            font.weight: Font.Bold
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 64
                        implicitHeight: 18
                        radius: 4
                        color: modelData.state === "LISTEN"
                            ? Theme.alpha(Theme.yellow, 0.13)
                            : (modelData.state === "ESTAB" ? Theme.alpha(Theme.green, 0.13) : Theme.surfaceCard)
                        Text {
                            anchors.centerIn: parent
                            text: modelData.state
                            color: modelData.state === "LISTEN"
                                ? Theme.yellow
                                : (modelData.state === "ESTAB" ? Theme.green : Theme.textMuted)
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
                        color: connRow.armed
                            ? Theme.alpha(Theme.red, 0.31)
                            : (ckMouse.containsMouse ? Theme.dangerTintHover : Theme.alpha(Theme.red, 0.10))
                        Text { anchors.centerIn: parent; text: connRow.armed ? "Confirm" : "Kill"; color: Theme.red; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.DemiBold }
                        MouseArea {
                            id: ckMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.tm.requestKill(connRow.kKey, modelData.pid, "TERM")
                        }
                    }

                    Item { visible: modelData.pid <= 1; Layout.preferredWidth: 52; height: 1 }
                }
            }
        }
    }
}
