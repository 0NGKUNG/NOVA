import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Lazy Startup entries view (Hyprland autostart + systemd --user + XDG) with Enable/Disable parity.
Rectangle {
    id: view

    required property var tm

    readonly property var filteredStartup: {
        const q = (view.tm.filterText || "").trim().toLowerCase();
        const src = TaskMonitor.startupItems || [];
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const it = src[i];
            if (!it) continue;
            if (q && (it.name + " " + it.detail + " " + it.source).toLowerCase().indexOf(q) === -1) continue;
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
            spacing: 8

            Item { width: 6; height: 1 }
            Text {
                text: "Hyprland autostart · systemd --user · XDG entries"
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.Medium
            }
            Item { Layout.fillWidth: true }
            Text {
                visible: TaskMonitor.extraStatusMsg.length > 0
                text: TaskMonitor.extraStatusMsg
                color: Theme.yellow
                font.family: Theme.fontUI
                font.pixelSize: 9
            }
            Text {
                text: view.filteredStartup.length + " entries"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            Rectangle {
                implicitWidth: stR.implicitWidth + 14
                implicitHeight: 23
                radius: 6
                color: stRM.containsMouse ? Theme.alpha(Theme.textWhite, 0.15) : Theme.surfaceCard

                Text {
                    id: stR
                    anchors.centerIn: parent
                    text: "↻ Refresh"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                }

                MouseArea {
                    id: stRM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: TaskMonitor.fetchStartup()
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
            model: view.filteredStartup

            delegate: Rectangle {
                required property var modelData
                width: ListView.view.width
                height: 38
                color: suMouse.containsMouse ? Theme.alpha(Theme.textWhite, 0.07) : "transparent"

                MouseArea { id: suMouse; anchors.fill: parent; hoverEnabled: true }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 10

                    Rectangle {
                        width: 7
                        height: 7
                        radius: 4
                        color: modelData.enabled ? Theme.green : Theme.textMuted
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            Layout.fillWidth: true
                            text: modelData.name
                            color: modelData.enabled ? Theme.textPrimary : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            text: modelData.detail
                            color: Theme.textMuted
                            font.family: Theme.fontIcon
                            font.pixelSize: 9
                            elide: Text.ElideMiddle
                        }
                    }

                    Rectangle {
                        implicitWidth: srcT.implicitWidth + 10
                        implicitHeight: 18
                        radius: 5
                        color: modelData.source === "Hyprland"
                            ? Theme.accentTint
                            : (modelData.source === "systemd --user" ? Theme.mauveTint : Theme.surfaceChip)
                        Text {
                            id: srcT
                            anchors.centerIn: parent
                            text: modelData.source
                            color: modelData.source === "Hyprland"
                                ? Theme.accent
                                : (modelData.source === "systemd --user" ? Theme.mauve : Theme.textSecondary)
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
                        color: modelData.enabled
                            ? (tgM.containsMouse ? Theme.dangerTintHover : Theme.dangerTint)
                            : (tgM.containsMouse ? Theme.successTintHover : Theme.successTint)
                        Text {
                            id: tgT
                            anchors.centerIn: parent
                            text: modelData.enabled ? "Disable" : "Enable"
                            color: modelData.enabled ? Theme.red : Theme.green
                            font.family: Theme.fontUI
                            font.pixelSize: 9
                            font.weight: Font.DemiBold
                        }
                        MouseArea {
                            id: tgM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: TaskMonitor.runServiceAction(modelData.enabled ? "disable" : "enable", modelData.unit, "user")
                        }
                    }

                    Text {
                        visible: !modelData.toggleable
                        Layout.preferredWidth: 52
                        horizontalAlignment: Text.AlignRight
                        text: modelData.enabled ? "Enabled" : "Off"
                        color: modelData.enabled ? Theme.green : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                    }
                }
            }
        }
    }
}
