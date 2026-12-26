import QtQuick
import "../config"

// Two-click armed destructive button with automatic timeout reset.
ActionPillButton {
    id: root

    property string label: "Delete"
    property string confirmLabel: "Confirm?"
    property int armMs: 3500
    property bool armed: false

    signal confirmed()

    function reset() {
        root.armed = false;
        armTimer.stop();
    }

    text: root.armed ? root.confirmLabel : root.label
    variant: root.armed ? "danger" : "ghost"

    Timer {
        id: armTimer
        interval: root.armMs
        repeat: false
        onTriggered: root.armed = false
    }

    onClicked: {
        if (!root.armed) {
            root.armed = true;
            armTimer.restart();
            return;
        }
        root.reset();
        root.confirmed();
    }
}
