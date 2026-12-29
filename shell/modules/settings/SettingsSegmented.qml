import QtQuick
import "../../config"

// Segmented pill selector with smooth active highlight and optional per-item accent tint.
Rectangle {
    id: seg

    property var model: [] // Array of { id, label, accent? }
    property string currentValue: ""
    property bool compact: false

    signal selected(string id)

    implicitWidth: segRow.implicitWidth + 6
    implicitHeight: seg.compact ? 28 : 32
    radius: 8
    color: Theme.alpha(Theme.textPrimary, 0.06)

    Row {
        id: segRow
        anchors.centerIn: parent
        spacing: 2

        Repeater {
            model: seg.model

            delegate: Rectangle {
                id: pill
                required property var modelData
                readonly property bool isActive: seg.currentValue === String(modelData.id)
                readonly property bool hasAccent: modelData.accent !== undefined && modelData.accent !== null

                // Lock width at DemiBold so switching active pill never shifts neighboring labels
                TextMetrics {
                    id: pillMetrics
                    font.family: Theme.fontUI
                    font.pixelSize: seg.compact ? 11 : 12
                    font.weight: Font.DemiBold
                    text: String(pill.modelData.label || "")
                }

                implicitWidth: Math.ceil(pillMetrics.width) + (seg.compact ? 18 : 22)
                height: seg.implicitHeight - 6
                radius: 6
                color: {
                    if (pill.isActive) {
                        return pill.hasAccent
                            ? Theme.alpha(pill.modelData.accent, 0.22)
                            : Theme.alpha(Theme.textPrimary, 0.16);
                    }
                    return pillMouse.containsMouse
                        ? Theme.alpha(Theme.textPrimary, 0.06)
                        : "transparent";
                }

                Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

                Text {
                    id: lbl
                    anchors.centerIn: parent
                    text: String(pill.modelData.label || "")
                    color: pill.isActive
                        ? (pill.hasAccent ? pill.modelData.accent : Theme.textPrimary)
                        : (pillMouse.containsMouse ? Theme.textSecondary : Theme.textSubtle)
                    font.family: Theme.fontUI
                    font.pixelSize: seg.compact ? 11 : 12
                    font.weight: pill.isActive ? Font.DemiBold : Font.Medium
                }

                MouseArea {
                    id: pillMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: seg.selected(String(pill.modelData.id))
                }
            }
        }
    }
}
