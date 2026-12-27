import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// 76px Session Context Telemetry Card shown at the bottom of AgentUsagePanel.
Rectangle {
    id: card

    required property var session
    required property bool isSessionLive
    required property string activeModelLabel
    property int ctxUsed: 0
    property int ctxWindow: 0
    property int ctxPct: 0
    property int turnsCount: 0
    property int clockTick: 0
    property string updatedAt: ""

    signal compactRequested()

    function pad2(n) {
        return n < 10 ? ("0" + n) : String(n);
    }

    function formatUpdatedAt(isoStr) {
        if (!isoStr) return "";
        const dt = new Date(String(isoStr));
        if (isNaN(dt.getTime())) return "";
        const diffSec = Math.max(0, Math.floor((Date.now() - dt.getTime()) / 1000));
        if (diffSec < 45) return "Updated just now";
        const mins = Math.floor(diffSec / 60);
        if (mins < 60) return "Updated " + mins + "m ago";
        return "Updated " + card.pad2(dt.getHours()) + ":" + card.pad2(dt.getMinutes());
    }

    Layout.preferredHeight: 76
    Layout.minimumHeight: 76
    Layout.maximumHeight: 76
    radius: 10
    color: Theme.surfaceSubtleCard

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        anchors.topMargin: 10
        anchors.bottomMargin: 10
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Text {
                text: "Session Context"
                color: Theme.textStrong
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            Text {
                text: "·"
                color: Theme.textFaint
                font.family: Theme.fontUI
                font.pixelSize: 11
            }

            Text {
                text: card.activeModelLabel
                color: Theme.textMetaBody
                font.family: Theme.fontUI
                font.pixelSize: 11
                elide: Text.ElideRight
                Layout.maximumWidth: 220
            }

            Item { Layout.fillWidth: true }

            Text {
                text: (card.session && card.ctxWindow > 0)
                    ? (U.formatCompactTokens(card.ctxUsed) + " / " + U.formatCompactTokens(card.ctxWindow) + " tokens · " + card.ctxPct + "%")
                    : "No active session"
                color: card.ctxPct >= 88
                    ? Theme.redSoft
                    : (card.ctxPct >= 70 ? Theme.yellowSoft : Theme.textMetaStrong)
                font.family: Theme.fontUI
                font.pixelSize: 11
            }

            Rectangle {
                visible: !!card.session && !card.isSessionLive && card.ctxUsed > 0
                Layout.leftMargin: 6
                implicitWidth: cmpLbl.implicitWidth + 14
                height: 20
                radius: 5
                color: cmpMouse.containsMouse ? Theme.accentTintHover : Theme.accentTint

                Text {
                    id: cmpLbl
                    anchors.centerIn: parent
                    text: "Compact"
                    color: cmpMouse.containsMouse ? Theme.textStrong : Theme.link
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: cmpMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.compactRequested()
                }
            }
        }

        // Context progress bar
        Item {
            id: ctxBarWrap
            Layout.fillWidth: true
            height: 6

            Rectangle {
                anchors.fill: parent
                radius: 3
                color: Theme.surfaceEffortDarkTrack
            }

            Rectangle {
                height: parent.height
                width: (card.ctxWindow > 0 && card.ctxUsed > 0)
                    ? Math.max(6, ctxBarWrap.width * (card.ctxPct / 100.0))
                    : 0
                radius: 3

                Behavior on width {
                    NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                }

                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop {
                        position: 0.0
                        color: card.ctxPct >= 88
                            ? Theme.verbRun
                            : (card.ctxPct >= 70 ? Theme.yellowSoft : Theme.link)
                    }
                    GradientStop {
                        position: 1.0
                        color: card.ctxPct >= 88
                            ? Theme.redSoft
                            : (card.ctxPct >= 70 ? Theme.verbRun : Theme.cyan)
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true

            Text {
                Layout.fillWidth: true
                text: card.session
                    ? (card.turnsCount + (card.turnsCount === 1 ? " turn" : " turns") + " · " + NovaDaemon.basenameOf(card.session.workspacePath || NovaDaemon.effectiveWorkspacePath))
                    : NovaDaemon.basenameOf(NovaDaemon.effectiveWorkspacePath)
                color: Theme.textMetaSubtle
                font.family: Theme.fontUI
                font.pixelSize: 10
                elide: Text.ElideRight
            }

            Text {
                visible: card.updatedAt.length > 0
                text: card.clockTick >= 0 ? card.formatUpdatedAt(card.updatedAt) : ""
                color: Theme.textMetaSubtle
                font.family: Theme.fontUI
                font.pixelSize: 10
            }
        }
    }
}
