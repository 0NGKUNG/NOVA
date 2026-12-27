import QtQuick
import "../../../config"

// Virtualized inline monospace unified diff viewer with Catppuccin tints and zero binding loops.
Rectangle {
    id: viewer

    property string unifiedDiff: ""
    property int maxHeight: 220
    property int lineCap: 240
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
    readonly property int maxChars: {
        let m = 0;
        const arr = viewer.visibleLines;
        for (let i = 0; i < arr.length; i++) {
            const len = String(arr[i] || "").length;
            if (len > m) m = len;
        }
        return m;
    }
    // Computed once from line length so ListView contentWidth has no width<->implicitWidth loop.
    readonly property int estimatedRowWidth: Math.max(viewer.width - 8, Math.ceil(viewer.maxChars * 6.4) + 20)

    function lineKind(line) {
        const s = String(line || "");
        if (s.indexOf("+++") === 0 || s.indexOf("---") === 0 || s.indexOf("diff --git") === 0 || s.indexOf("index ") === 0) return "meta";
        if (s.indexOf("@@") === 0) return "hunk";
        if (s.indexOf("+") === 0) return "add";
        if (s.indexOf("-") === 0) return "del";
        return "ctx";
    }

    function lineBg(kind) {
        if (kind === "add") return Theme.alpha(Theme.green, 0.09);
        if (kind === "del") return Theme.alpha(Theme.red, 0.09);
        if (kind === "hunk") return Theme.alpha(Theme.accent, 0.09);
        return "transparent";
    }

    function lineFg(kind) {
        if (kind === "add") return Theme.green;
        if (kind === "del") return Theme.red;
        if (kind === "hunk") return Theme.accent;
        if (kind === "meta") return Theme.textMetaSubtle;
        return Theme.textBody;
    }

    visible: viewer.allLines.length > 0
    radius: 6
    color: Theme.surfaceInset
    implicitHeight: Math.min(viewer.maxHeight, (viewer.visibleLines.length * 15) + (viewer.isTruncated ? 22 : 0) + 8)
    clip: true

    ListView {
        id: diffList
        anchors.fill: parent
        anchors.margins: 4
        model: viewer.visibleLines
        contentWidth: viewer.estimatedRowWidth
        flickableDirection: Flickable.AutoFlickIfNeeded
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        cacheBuffer: 240

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const dy = event.pixelDelta.y !== 0 ? event.pixelDelta.y : event.angleDelta.y * 0.45;
                const dx = event.pixelDelta.x !== 0 ? event.pixelDelta.x : event.angleDelta.x * 0.45;
                const maxX = Math.max(0, diffList.contentWidth - diffList.width);
                const maxY = Math.max(0, diffList.contentHeight - diffList.height);
                if (event.modifiers & Qt.ShiftModifier) {
                    const step = dx !== 0 ? dx : dy;
                    diffList.contentX = Math.max(0, Math.min(maxX, diffList.contentX - step));
                } else {
                    if (dy !== 0) diffList.contentY = Math.max(0, Math.min(maxY, diffList.contentY - dy));
                    if (dx !== 0) diffList.contentX = Math.max(0, Math.min(maxX, diffList.contentX - dx));
                }
                event.accepted = true;
            }
        }

        delegate: Rectangle {
            required property var modelData
            readonly property string kind: viewer.lineKind(modelData)

            width: viewer.estimatedRowWidth
            height: 15
            color: viewer.lineBg(kind)

            Text {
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

        footer: Item {
            width: viewer.estimatedRowWidth
            height: viewer.isTruncated ? 22 : 0
            visible: viewer.isTruncated

            Rectangle {
                anchors.fill: parent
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
        visible: diffList.contentHeight > diffList.height && diffList.height > 0
        anchors.right: parent.right
        anchors.rightMargin: 2
        width: 3
        radius: 2
        color: Theme.alpha(Theme.textBody, 0.27)
        height: Math.max(18, (diffList.height / Math.max(1, diffList.contentHeight)) * diffList.height)
        y: 4 + (diffList.contentY / Math.max(1, diffList.contentHeight - diffList.height)) * Math.max(0, diffList.height - height)
    }
}
