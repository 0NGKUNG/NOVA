import QtQuick
import "../../config"

// Viewport-pinned, borderless, hover-widening, click-and-drag scrollbar for any Flickable.
// Because Qt Quick reparents Flickable children into contentItem, pin y to flickable.contentY
// and read pointer positions in fixed flickable viewport coordinates to avoid drag feedback loops.
Item {
    id: sb

    required property Flickable flickable

    readonly property real maxScroll: Math.max(0, sb.flickable.contentHeight - sb.flickable.height)
    readonly property bool needed: sb.maxScroll > 2
    readonly property real trackTop: 6
    readonly property real trackHeight: Math.max(1, sb.height - 12)
    readonly property real thumbHeight: Math.max(
        32,
        Math.min(sb.trackHeight, sb.trackHeight * (sb.flickable.height / Math.max(1, sb.flickable.contentHeight)))
    )
    readonly property real scrollRatio: sb.maxScroll > 0
        ? Math.max(0, Math.min(1, sb.flickable.contentY / sb.maxScroll))
        : 0
    readonly property real thumbY: sb.trackTop + sb.scrollRatio * Math.max(0, sb.trackHeight - sb.thumbHeight)

    property real _dragOffset: 0

    visible: sb.needed
    x: sb.flickable.width - sb.width
    y: sb.flickable.contentY
    width: 12
    height: sb.flickable.height
    z: 20

    function _scrollToViewportY(vy) {
        const travel = Math.max(1, sb.trackHeight - sb.thumbHeight);
        const top = vy - sb._dragOffset - sb.trackTop;
        const frac = Math.max(0, Math.min(1, top / travel));
        sb.flickable.contentY = frac * sb.maxScroll;
    }

    Rectangle {
        id: thumb
        anchors.right: parent.right
        anchors.rightMargin: 3
        y: sb.thumbY
        width: (sbArea.containsMouse || sbArea.pressed) ? 6 : 4
        height: sb.thumbHeight
        radius: width / 2
        color: Theme.alpha(
            Theme.textPrimary,
            sbArea.pressed ? 0.48 : ((sbArea.containsMouse || sb.flickable.moving) ? 0.34 : 0.16)
        )

        Behavior on width { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
    }

    MouseArea {
        id: sbArea
        anchors.fill: parent
        hoverEnabled: true
        preventStealing: true
        cursorShape: Qt.PointingHandCursor

        onPressed: mouse => {
            if (!sb.needed) return;
            const vy = sb.flickable.mapFromItem(sb, 0, mouse.y).y;
            if (vy >= sb.thumbY && vy <= sb.thumbY + sb.thumbHeight) {
                sb._dragOffset = vy - sb.thumbY;
            } else {
                sb._dragOffset = sb.thumbHeight / 2;
                sb._scrollToViewportY(vy);
            }
        }

        onPositionChanged: mouse => {
            if (!pressed || !sb.needed) return;
            const vy = sb.flickable.mapFromItem(sb, 0, mouse.y).y;
            sb._scrollToViewportY(vy);
        }
    }
}
