import QtQuick
import Quickshell.Hyprland
import Quickshell.Wayland

// Shared Hyprland 0.57 safe layer-shell focus controller.
// Uses OnDemand + HyprlandFocusGrab while open, and a 2-step OnDemand -> None
// release timer on close so refocusLastWindow() never snaps back to a stale workspace.
Item {
    id: ctrl

    required property var targetWindow
    property Item focusItem: null
    property bool active: true
    property string focusStage: active ? "ondemand" : "none"
    readonly property int keyboardFocus: ctrl.focusStage === "ondemand"
        ? WlrKeyboardFocus.OnDemand
        : WlrKeyboardFocus.None
    property int grabDelayMs: 16
    property int focusDelayMs: 32
    property int releaseDelayMs: 35

    visible: false
    width: 0
    height: 0

    HyprlandFocusGrab {
        id: openFocusGrab
        windows: ctrl.targetWindow ? [ ctrl.targetWindow ] : []
        active: false
        onCleared: {
            active = false;
        }
    }

    Timer {
        id: grabActivateTimer
        interval: ctrl.grabDelayMs
        repeat: false
        onTriggered: {
            if (ctrl.active) openFocusGrab.active = true;
        }
    }

    Timer {
        id: refocusAfterGrabTimer
        interval: ctrl.focusDelayMs
        repeat: false
        onTriggered: {
            if (ctrl.active && ctrl.focusItem) ctrl.focusItem.forceActiveFocus();
        }
    }

    Timer {
        id: releaseFocusTimer
        interval: ctrl.releaseDelayMs
        repeat: false
        onTriggered: {
            if (!ctrl.active) ctrl.focusStage = "none";
        }
    }

    function pulseOpen() {
        if (!ctrl.active) return;
        releaseFocusTimer.stop();
        ctrl.focusStage = "ondemand";
        openFocusGrab.active = false;
        grabActivateTimer.restart();
        refocusAfterGrabTimer.restart();
    }

    function beginRelease() {
        grabActivateTimer.stop();
        refocusAfterGrabTimer.stop();
        openFocusGrab.active = false;
        if (ctrl.focusStage !== "none") {
            ctrl.focusStage = "ondemand";
            releaseFocusTimer.restart();
        } else {
            releaseFocusTimer.stop();
        }
    }

    onActiveChanged: {
        if (ctrl.active) ctrl.pulseOpen();
        else ctrl.beginRelease();
    }

    Component.onCompleted: {
        if (ctrl.active) ctrl.pulseOpen();
    }
}
