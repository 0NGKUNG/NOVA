pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Pam
import "."

// Native Wayland session lock state & PAM authentication controller.
// Uses Quickshell.Services.Pam directly (zero external hyprlock / shell spawns).
Singleton {
    id: root

    property bool locked: false
    property bool unlocking: false
    property bool secure: false
    property bool authenticating: false
    property string passwordText: ""
    property string _pendingPassword: ""
    property string statusMessage: ""
    property bool errorFlash: false
    property int failedAttempts: 0
    readonly property string currentUser: String(Quickshell.env("USER") || "").trim()

    signal focusPasswordRequested()

    function triggerErrorFlash() {
        root.errorFlash = false;
        root.errorFlash = true;
        errorFlashTimer.restart();
    }

    function lock() {
        if (root.locked) {
            root.focusPasswordRequested();
            return;
        }
        IslandState.close();
        IslandState.closeSettings();
        IslandState.closeOverview();
        WallpaperService.closePicker();
        if (CaptureService.phase === "picking" || CaptureService.phase === "preview") {
            CaptureService.cancel();
        }
        pamTimeoutTimer.stop();
        unlockAnimTimer.stop();
        errorFlashTimer.stop();
        root.passwordText = "";
        root._pendingPassword = "";
        root.statusMessage = "";
        root.errorFlash = false;
        root.authenticating = false;
        root.unlocking = false;
        root.locked = true;
        Qt.callLater(() => root.focusPasswordRequested());
    }

    function submitPassword() {
        if (!root.locked || root.authenticating || root.unlocking) return;
        if (root.passwordText.length === 0) {
            root.statusMessage = "Enter password";
            root.triggerErrorFlash();
            root.focusPasswordRequested();
            return;
        }
        if (!root.currentUser) {
            root.passwordText = "";
            root.statusMessage = "No active user found";
            root.triggerErrorFlash();
            return;
        }
        root._pendingPassword = root.passwordText;
        root.passwordText = "";
        root.statusMessage = "";
        root.errorFlash = false;
        root.authenticating = true;
        pamTimeoutTimer.restart();
        if (!pam.start()) {
            pamTimeoutTimer.stop();
            root._pendingPassword = "";
            root.authenticating = false;
            root.statusMessage = "Could not start authentication";
            root.triggerErrorFlash();
            root.focusPasswordRequested();
        }
    }

    function clearInput() {
        root.passwordText = "";
        root.statusMessage = "";
        root.errorFlash = false;
    }

    function powerAction(kind) {
        const k = String(kind || "").trim().toLowerCase();
        if (k !== "suspend" && k !== "reboot" && k !== "poweroff") return;
        Quickshell.execDetached(["systemctl", k]);
    }

    function debugState() {
        return {
            locked: !!root.locked,
            unlocking: !!root.unlocking,
            secure: !!root.secure,
            authenticating: !!root.authenticating,
            failedAttempts: Number(root.failedAttempts || 0),
            currentUser: root.currentUser,
            hasStatusMessage: root.statusMessage.length > 0
        };
    }

    Timer {
        id: unlockAnimTimer
        interval: 280
        repeat: false
        onTriggered: {
            root.locked = false;
            root.unlocking = false;
        }
    }

    Timer {
        id: pamTimeoutTimer
        interval: 12000
        repeat: false
        onTriggered: {
            pam.abort();
            root._pendingPassword = "";
            root.passwordText = "";
            root.authenticating = false;
            root.statusMessage = "Authentication timed out";
            root.triggerErrorFlash();
            root.focusPasswordRequested();
        }
    }

    Timer {
        id: errorFlashTimer
        interval: 420
        repeat: false
        onTriggered: root.errorFlash = false
    }

    PamContext {
        id: pam
        configDirectory: "/etc/pam.d"
        config: "login"
        user: root.currentUser

        onPamMessage: {
            if (pam.responseRequired) {
                const pwd = root._pendingPassword;
                root._pendingPassword = "";
                pam.respond(pwd);
            }
        }

        onCompleted: result => {
            pamTimeoutTimer.stop();
            root._pendingPassword = "";
            root.authenticating = false;
            if (result === PamResult.Success) {
                root.passwordText = "";
                root.statusMessage = "";
                root.failedAttempts = 0;
                root.errorFlash = false;
                root.unlocking = true;
                unlockAnimTimer.restart();
            } else if (result === PamResult.MaxTries) {
                root.passwordText = "";
                root.failedAttempts += 1;
                root.statusMessage = "Too many attempts — try again";
                root.triggerErrorFlash();
                root.focusPasswordRequested();
            } else {
                root.passwordText = "";
                root.failedAttempts += 1;
                root.statusMessage = "Incorrect password";
                root.triggerErrorFlash();
                root.focusPasswordRequested();
            }
        }

        onError: _err => {
            pamTimeoutTimer.stop();
            root._pendingPassword = "";
            root.passwordText = "";
            root.authenticating = false;
            root.statusMessage = "Authentication error";
            root.triggerErrorFlash();
            root.focusPasswordRequested();
        }
    }
}
