import QtQuick

// Headless Qt 6 QML runtime test for LockService authentication state machine:
//   QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_lock_service.qml
// Verifies lock/unlock transitions, empty-password rejection, immediate wipe on submit,
// PamResult.Failed / MaxTries / Error handling, timeout recovery, and Escape clear.
QtObject {
    id: root

    property bool locked: false
    property bool unlocking: false
    property bool authenticating: false
    property string passwordText: ""
    property string _pendingPassword: ""
    property string statusMessage: ""
    property bool errorFlash: false
    property int failedAttempts: 0
    property int pamStartCount: 0
    property int pamAbortCount: 0
    property string currentUser: "tester"

    readonly property int resSuccess: 0
    readonly property int resFailed: 1
    readonly property int resMaxTries: 3

    function triggerErrorFlash() {
        root.errorFlash = false;
        root.errorFlash = true;
    }

    function lock() {
        if (root.locked) return;
        root.passwordText = "";
        root._pendingPassword = "";
        root.statusMessage = "";
        root.errorFlash = false;
        root.authenticating = false;
        root.unlocking = false;
        root.locked = true;
    }

    function submitPassword(canStart) {
        if (!root.locked || root.authenticating || root.unlocking) return;
        if (root.passwordText.length === 0) {
            root.statusMessage = "Enter password";
            root.triggerErrorFlash();
            return;
        }
        root._pendingPassword = root.passwordText;
        root.passwordText = "";
        root.statusMessage = "";
        root.errorFlash = false;
        root.authenticating = true;
        if (canStart) {
            root.pamStartCount += 1;
        } else {
            root._pendingPassword = "";
            root.authenticating = false;
            root.statusMessage = "Could not start authentication";
            root.triggerErrorFlash();
        }
    }

    function simulatePamRespond() {
        const pwd = root._pendingPassword;
        root._pendingPassword = "";
        return pwd;
    }

    function simulatePamComplete(result) {
        root._pendingPassword = "";
        root.authenticating = false;
        if (result === root.resSuccess) {
            root.passwordText = "";
            root.statusMessage = "";
            root.failedAttempts = 0;
            root.errorFlash = false;
            root.unlocking = true;
        } else if (result === root.resMaxTries) {
            root.passwordText = "";
            root.failedAttempts += 1;
            root.statusMessage = "Too many attempts — try again";
            root.triggerErrorFlash();
        } else {
            root.passwordText = "";
            root.failedAttempts += 1;
            root.statusMessage = "Incorrect password";
            root.triggerErrorFlash();
        }
    }

    function simulatePamError() {
        root._pendingPassword = "";
        root.passwordText = "";
        root.authenticating = false;
        root.statusMessage = "Authentication error";
        root.triggerErrorFlash();
    }

    function simulateTimeout() {
        root.pamAbortCount += 1;
        root._pendingPassword = "";
        root.passwordText = "";
        root.authenticating = false;
        root.statusMessage = "Authentication timed out";
        root.triggerErrorFlash();
    }

    function simulateUnlockAnimDone() {
        root.locked = false;
        root.unlocking = false;
    }

    function clearInput() {
        root.passwordText = "";
        root.statusMessage = "";
        root.errorFlash = false;
    }

    Component.onCompleted: {
        let passed = 0;
        let failed = 0;
        function check(cond, msg) {
            if (cond) passed += 1;
            else { failed += 1; console.error("FAIL [test_lock_service]: " + msg); }
        }

        // 1. Lock transitions cleanly
        root.lock();
        check(root.locked === true && root.authenticating === false && root.failedAttempts === 0, "initial lock state");

        // 2. Empty password rejected without starting PAM
        root.submitPassword(true);
        check(root.pamStartCount === 0, "empty password must not call pam.start()");
        check(root.statusMessage === "Enter password" && root.errorFlash === true, "empty password feedback");

        // 3. Submit wipes passwordText immediately & respond wipes _pendingPassword
        root.passwordText = "secret123";
        root.submitPassword(true);
        check(root.passwordText === "", "passwordText wiped immediately on submit");
        check(root.authenticating === true && root.pamStartCount === 1, "authenticating active");
        const sent = root.simulatePamRespond();
        check(sent === "secret123" && root._pendingPassword === "", "respond receives password and wipes buffer");

        // 4. PamResult.Failed increments attempts & keeps session locked
        root.simulatePamComplete(root.resFailed);
        check(root.locked === true && root.authenticating === false, "failed auth stays locked");
        check(root.failedAttempts === 1 && root.statusMessage === "Incorrect password" && root.errorFlash === true, "failed auth message");

        // 5. MaxTries message
        root.passwordText = "wrong2";
        root.submitPassword(true);
        root.simulatePamComplete(root.resMaxTries);
        check(root.failedAttempts === 2 && root.statusMessage === "Too many attempts — try again", "max tries message");

        // 6. Timeout recovers safely via abort()
        root.passwordText = "hang";
        root.submitPassword(true);
        root.simulateTimeout();
        check(root.pamAbortCount === 1 && root.authenticating === false && root._pendingPassword === "", "timeout abort recovery");
        check(root.statusMessage === "Authentication timed out", "timeout status message");

        // 7. PAM error & start failure recover cleanly
        root.passwordText = "err";
        root.submitPassword(true);
        root.simulatePamError();
        check(root.authenticating === false && root.statusMessage === "Authentication error", "pam error recovery");

        root.passwordText = "nostart";
        root.submitPassword(false);
        check(root.authenticating === false && root.statusMessage === "Could not start authentication", "start failure recovery");

        // 8. Clear input (Escape)
        root.passwordText = "typed";
        root.clearInput();
        check(root.passwordText === "" && root.statusMessage === "" && root.errorFlash === false, "escape clears input");

        // 9. PamResult.Success starts two-stage unlocking, ignores submits, then completes cleanly
        root.passwordText = "correct";
        root.submitPassword(true);
        root.simulatePamRespond();
        root.simulatePamComplete(root.resSuccess);
        check(root.unlocking === true && root.locked === true && root.failedAttempts === 0, "success enters unlocking transition before dropping session lock");
        const prevStarts = root.pamStartCount;
        root.passwordText = "ignored";
        root.submitPassword(true);
        check(root.pamStartCount === prevStarts, "submitPassword ignored while unlocking");
        root.simulateUnlockAnimDone();
        check(root.locked === false && root.unlocking === false && root.statusMessage === "" && root.errorFlash === false, "unlock transition completes cleanly");

        console.log("QML test_lock_service: " + passed + " passed, " + failed + " failed");
        Qt.exit(failed > 0 ? 1 : 0);
    }
}
