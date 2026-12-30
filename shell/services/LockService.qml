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
    property bool inPlaceFallback: false
    property bool authenticating: false
    property string passwordText: ""
    property string _pendingPassword: ""
    property string statusMessage: ""
    property string _pamNotice: ""
    property bool errorFlash: false
    property int failedAttempts: 0
    readonly property string currentUser: String(Quickshell.env("USER") || "").trim()
    readonly property bool standaloneMode: Quickshell.env("NOVA_LOCK_STANDALONE") === "1"

    signal focusPasswordRequested()

    function triggerErrorFlash() {
        root.errorFlash = false;
        root.errorFlash = true;
        errorFlashTimer.restart();
    }

    function ensureStandby() {
        if (root.standaloneMode) return;
        const launcher = String(Qt.resolvedUrl("../scripts/nova-lock")).replace(/^file:\/\//, "");
        try {
            Quickshell.execDetached([launcher, "--standby"]);
        } catch (e) {
            FaultGuard.reportFault("lock", "Failed to start lock standby: " + String(e), "cold_fallback");
        }
    }

    function lock() {
        if (!root.standaloneMode) {
            IslandState.close();
            IslandState.closeSettings();
            IslandState.closeOverview();
            WallpaperService.closePicker();
            if (CaptureService.phase === "picking" || CaptureService.phase === "preview") {
                CaptureService.cancel();
            }
            const launcher = String(Qt.resolvedUrl("../scripts/nova-lock")).replace(/^file:\/\//, "");
            try {
                Quickshell.execDetached([
                    "env",
                    "NOVA_LOCK_WALLPAPER=" + String(WallpaperService.effectivePath || ""),
                    "NOVA_LOCK_FIT_MODE=" + String(WallpaperService.fitMode || "cover"),
                    "NOVA_LOCK_SOLID_BLACK=" + (WallpaperService.effectiveSolidBlack ? "1" : "0"),
                    launcher
                ]);
            } catch (e) {
                FaultGuard.reportFault("lock", "Failed to launch isolated nova-lock: " + String(e), "aborted_lock");
            }
            return;
        }
        if (root.locked) {
            root.focusPasswordRequested();
            return;
        }
        pamTimeoutTimer.stop();
        unlockAnimTimer.stop();
        errorFlashTimer.stop();
        root.passwordText = "";
        root._pendingPassword = "";
        root.statusMessage = "";
        root._pamNotice = "";
        root.errorFlash = false;
        root.authenticating = false;
        root.unlocking = false;
        root.inPlaceFallback = false;
        root.locked = true;
        Qt.callLater(() => root.focusPasswordRequested());
    }

    function testSimulateAuthFail() {
        if (Quickshell.env("NOVA_LOCK_TEST_MODE") !== "1") return false;
        if (!root.locked || root.authenticating || root.unlocking) return false;
        root.passwordText = "";
        root._pendingPassword = "";
        root.failedAttempts += 1;
        root.statusMessage = "Incorrect password";
        root.triggerErrorFlash();
        root.focusPasswordRequested();
        return true;
    }

    function testTriggerUnlock() {
        if (Quickshell.env("NOVA_LOCK_TEST_MODE") !== "1") return false;
        if (!root.locked || root.unlocking) return false;
        pamTimeoutTimer.stop();
        root._pendingPassword = "";
        root.passwordText = "";
        root.statusMessage = "";
        root.authenticating = false;
        root.failedAttempts = 0;
        root.errorFlash = false;
        root.unlocking = true;
        unlockAnimTimer.restart();
        return true;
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
        root._pamNotice = "";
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
            hasStatusMessage: root.statusMessage.length > 0,
            isolatedProcess: !root.standaloneMode,
            inPlaceFallback: !!root.inPlaceFallback
        };
    }

    Timer {
        id: unlockAnimTimer
        interval: 390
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
            } else {
                const msg = String(pam.message || "").trim();
                if (msg.length > 0) {
                    root._pamNotice = root._pamNotice.length > 0 ? (root._pamNotice + " " + msg) : msg;
                    root.statusMessage = root._pamNotice;
                }
            }
        }

        onCompleted: result => {
            pamTimeoutTimer.stop();
            root._pendingPassword = "";
            root.authenticating = false;
            if (result === PamResult.Success) {
                root.passwordText = "";
                root.statusMessage = "";
                root._pamNotice = "";
                root.failedAttempts = 0;
                root.errorFlash = false;
                root.unlocking = true;
                unlockAnimTimer.restart();
            } else if (result === PamResult.MaxTries) {
                root.passwordText = "";
                root.failedAttempts += 1;
                root.statusMessage = root._pamNotice.length > 0 ? root._pamNotice : "Too many attempts — try again";
                root.triggerErrorFlash();
                root.focusPasswordRequested();
            } else {
                root.passwordText = "";
                root.failedAttempts += 1;
                root.statusMessage = root._pamNotice.length > 0 ? root._pamNotice : "Incorrect password";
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
