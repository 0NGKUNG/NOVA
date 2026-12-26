import QtQuick
import QtQuick.Layouts
import "../../../config"

// Compact inline monospace unified diff viewer with Catppuccin tints.
Rectangle {
    id: viewer

    property string unifiedDiff: ""
    property int maxHeight: 220
    property int lineCap: 120
    property bool expandedAll: false

    readonly property var allLines: {
        const raw = String(viewer.unifiedDiff || "");
        if (!raw) return [];
        const lines = raw.replace(/\r\n/g, "\n").split("\n");
        while (lines.length > 0 && lines[lines.length - 1] === "") lines.pop();
        return lines;
    }
    readonly property bool isTruncated: !viewer.expandedAll && viewer.allLines.length > viewer.lineCap
    readonly property var visibleLines: viewer.isTruncated
        ? viewer.allLines.slice(0, viewer.lineCap)
        : viewer.allLines

    function lineKind(line) {
        const s = String(line || "");
        if (s.indexOf("+++") === 0 || s.indexOf("---") === 0 || s.indexOf("diff --git") === 0 || s.indexOf("index ") === 0) return "meta";
        if (s.indexOf("@@") === 0) return "hunk";
        if (s.indexOf("+") === 0) return "add";
        if (s.indexOf("-") === 0) return "del";
        return "ctx";
    }

    function lineBg(kind) {
        if (kind === "add") return "#18a6e3a1";
        if (kind === "del") return "#18f38ba8";
        if (kind === "hunk") return "#1889b4fa";
        return "transparent";
    }

    function lineFg(kind) {
        if (kind === "add") return "#a6e3a1";
        if (kind === "del") return "#f38ba8";
        if (kind === "hunk") return "#89b4fa";
        if (kind === "meta") return "#7d86a4";
        return "#a8b0cb";
    }

    visible: viewer.allLines.length > 0
    radius: 6
    color: "#40090912"
    implicitHeight: Math.min(viewer.maxHeight, diffCol.implicitHeight + 8)
    clip: true

    Flickable {
        id: diffFlick
        anchors.fill: parent
        anchors.margins: 4
        contentWidth: Math.max(width, diffCol.implicitWidth)
        contentHeight: diffCol.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const dy = event.pixelDelta.y !== 0 ? event.pixelDelta.y : event.angleDelta.y * 0.45;
                const dx = event.pixelDelta.x !== 0 ? event.pixelDelta.x : event.angleDelta.x * 0.45;
                const maxX = Math.max(0, diffFlick.contentWidth - diffFlick.width);
                const maxY = Math.max(0, diffFlick.contentHeight - diffFlick.height);
                if (event.modifiers & Qt.ShiftModifier) {
                    const step = dx !== 0 ? dx : dy;
                    diffFlick.contentX = Math.max(0, Math.min(maxX, diffFlick.contentX - step));
                } else {
                    if (dy !== 0) diffFlick.contentY = Math.max(0, Math.min(maxY, diffFlick.contentY - dy));
                    if (dx !== 0) diffFlick.contentX = Math.max(0, Math.min(maxX, diffFlick.contentX - dx));
                }
                event.accepted = true;
            }
        }

        Column {
            id: diffCol
            width: Math.max(viewer.width - 8, implicitWidth)
            spacing: 0

            Repeater {
                model: viewer.visibleLines
                delegate: Rectangle {
                    required property var modelData
                    readonly property string kind: viewer.lineKind(modelData)

                    width: diffCol.width
                    implicitWidth: lineTxt.implicitWidth + 14
                    height: 15
                    color: viewer.lineBg(kind)

                    Text {
                        id: lineTxt
                        anchors.left: parent.left
                        anchors.leftMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(modelData || " ")
                        textFormat: Text.PlainText
                        color: viewer.lineFg(parent.kind)
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                    }
                }
            }

            Rectangle {
                visible: viewer.isTruncated
                width: diffCol.width
                height: 22
                color: showMoreMouse.containsMouse ? Theme.glassPillHover : "transparent"

                Text {
                    anchors.centerIn: parent
                    text: "Show all " + viewer.allLines.length + " lines (" + (viewer.allLines.length - viewer.lineCap) + " more)"
                    color: Theme.accent
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: showMoreMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: viewer.expandedAll = true
                }
            }
        }
    }

    // Subtle vertical scroll thumb
    Rectangle {
        visible: diffFlick.contentHeight > diffFlick.height && diffFlick.height > 0
        anchors.right: parent.right
        anchors.rightMargin: 2
        width: 3
        radius: 2
        color: "#44a8b0cb"
        height: Math.max(18, (diffFlick.height / Math.max(1, diffFlick.contentHeight)) * diffFlick.height)
        y: 4 + (diffFlick.contentY / Math.max(1, diffFlick.contentHeight - diffFlick.height)) * Math.max(0, diffFlick.height - height)
    }
}
