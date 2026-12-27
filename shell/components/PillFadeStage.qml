import QtQuick
import "../config"

// Standardized opacity + scale tuck transition wrapper for collapsed notch pills.
Item {
    id: stage

    property bool shown: false
    property int fadeInMs: 160
    property int fadeOutMs: 110
    property int tuckDelayMs: 60
    property real tuckScale: 0.92
    property bool _delayedVisible: false

    default property alias content: inner.data

    visible: stage._delayedVisible || stage.shown || stage.opacity > 0.01
    opacity: stage.shown ? 1.0 : 0.0
    scale: stage.shown ? 1.0 : stage.tuckScale

    Behavior on opacity {
        NumberAnimation {
            duration: stage.shown ? stage.fadeInMs : stage.fadeOutMs
            easing.type: Easing.OutCubic
        }
    }

    Behavior on scale {
        NumberAnimation {
            duration: stage.shown ? stage.fadeInMs : stage.fadeOutMs
            easing.type: Easing.OutCubic
        }
    }

    Timer {
        id: hideTimer
        interval: stage.tuckDelayMs + stage.fadeOutMs
        repeat: false
        onTriggered: {
            if (!stage.shown) stage._delayedVisible = false;
        }
    }

    onShownChanged: {
        if (stage.shown) {
            hideTimer.stop();
            stage._delayedVisible = true;
        } else {
            hideTimer.restart();
        }
    }

    Component.onCompleted: stage._delayedVisible = stage.shown

    Item {
        id: inner
        anchors.fill: parent
    }
}
