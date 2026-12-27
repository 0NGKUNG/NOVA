import QtQuick
import QtQuick.Layouts
import "../../../config"

// Renders a single AGY quota group card (e.g., Gemini Models / Claude & GPT Models)
// with horizontal gradient bars and reset countdown labels.
Rectangle {
    id: card

    required property string groupTitle
    required property var items
    property int groupIndex: 0
    property int clockTick: 0

    function windowLabel(item) {
        const w = String((item && item.window) || "").toLowerCase();
        if (w === "5h") return "5-Hour Limit";
        if (w === "weekly") return "Weekly Limit";
        return String((item && item.name) || "Quota");
    }

    function pad2(n) {
        return n < 10 ? ("0" + n) : String(n);
    }

    function formatReset(isoStr) {
        if (!isoStr) return "Full capacity · ready";
        const dt = new Date(String(isoStr));
        const ms = dt.getTime() - Date.now();
        if (isNaN(dt.getTime())) return String(isoStr);
        if (ms <= 0) return "Resets soon";

        const totalMin = Math.max(1, Math.floor(ms / 60000));
        const days = Math.floor(totalMin / 1440);
        const hours = Math.floor((totalMin % 1440) / 60);
        const mins = totalMin % 60;

        let rel = "";
        if (days > 0) rel = days + "d " + hours + "h";
        else if (hours > 0) rel = hours + "h " + mins + "m";
        else rel = mins + "m";

        const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        const hhmm = card.pad2(dt.getHours()) + ":" + card.pad2(dt.getMinutes());
        if (days >= 1 || ms > 86400000) {
            return "Resets in " + rel + " · " + months[dt.getMonth()] + " " + dt.getDate() + " " + hhmm;
        }
        return "Resets in " + rel + " · " + hhmm;
    }

    radius: 10
    color: Theme.surfaceSubtleCard

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        anchors.topMargin: 12
        anchors.bottomMargin: 12
        spacing: 11

        // Group title
        RowLayout {
            Layout.fillWidth: true
            spacing: 7

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 7
                height: 7
                radius: 4
                color: card.groupIndex === 0 ? Theme.link : Theme.verbSearch
            }

            Text {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: card.groupTitle
                color: Theme.textStrong
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
        }

        // Quota windows (weekly then 5h)
        Repeater {
            model: card.items

            delegate: ColumnLayout {
                id: wItem
                required property var modelData
                readonly property int pct: Math.max(0, Math.min(100, Math.round(Number(wItem.modelData.remainingPercent || 0))))

                Layout.fillWidth: true
                spacing: 5

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        Layout.fillWidth: true
                        text: card.windowLabel(wItem.modelData)
                        color: Theme.textBody
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.Medium
                    }

                    Text {
                        text: wItem.pct + "%"
                        color: Theme.quotaColor(wItem.pct)
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                }

                Item {
                    id: qTrackWrap
                    Layout.fillWidth: true
                    height: 10

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        x: -1
                        width: Math.min(qTrackWrap.width + 2, qFill.width + 2)
                        height: 10
                        radius: 5
                        color: Theme.quotaColor(wItem.pct)
                        opacity: wItem.pct > 0 ? 0.12 : 0.0
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 6
                        radius: 3
                        color: Theme.surfaceEffortDarkTrack
                    }

                    Rectangle {
                        id: qFill
                        anchors.verticalCenter: parent.verticalCenter
                        x: 0
                        width: wItem.pct > 0
                            ? Math.max(6, qTrackWrap.width * (wItem.pct / 100.0))
                            : 0
                        height: 6
                        radius: 3

                        Behavior on width {
                            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                        }

                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Theme.quotaGradStart(wItem.pct) }
                            GradientStop { position: 1.0; color: Theme.quotaGradEnd(wItem.pct) }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: card.clockTick >= 0 ? card.formatReset(wItem.modelData.resetsAt) : ""
                    color: Theme.textMetaBody
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }
            }
        }

        Item { Layout.fillHeight: true }
    }
}
