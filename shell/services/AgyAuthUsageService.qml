pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"
import "."

// AGY account auth, login/logout flows, and cached quota polling.
// Uses native FileView for nova-agy-usage.json and emits signals for Island navigation.
Singleton {
    id: root

    signal loginStarted()
    signal loginFlowFinished(bool reopen)

    property bool warmActive: false
    property var agyUsage: null
    property bool agyUsageLoading: false
    property string agyUsageError: ""
    property string agyAccountEmail: ""
    property bool agyAuthBusy: false
    property bool agyAuthLoggingIn: false
    property string agyAuthUrl: ""
    property string agyAuthError: ""
    property string agyAuthStatus: ""
    property bool _loginCancelled: false
    property int _loginAttemptId: 0
    property bool _reopenAfterLogin: false
    property var _loginCallback: null
    property var _logoutCallback: null
    property double _lastUsageFetchMs: 0
    property bool _accountLoadedOnce: false

    readonly property string usageCachePath: Config.cacheDir + "/nova-agy-usage.json"

    // Loads last known AGY quota from disk cache for instant 0ms /usage render
    FileView {
        id: usageCacheFile
        path: root.usageCachePath
        preload: true
        atomicWrites: true
        printErrors: false
        onLoaded: {
            const raw = String(usageCacheFile.text() || "").trim();
            if (!raw || root.agyUsage) return;
            try {
                const parsed = JSON.parse(raw);
                if (parsed && parsed.windows) {
                    root.agyUsage = parsed;
                }
            } catch (e) {}
        }
    }

    function _saveUsageCache(usageObj) {
        if (!usageObj) return;
        try {
            usageCacheFile.setText(JSON.stringify(usageObj));
        } catch (e) {}
    }

    function _clearUsageCache() {
        try {
            usageCacheFile.setText("");
        } catch (e) {}
    }

    // Quietly keeps AGY quota warm only when Agent cockpit is visible and not fullscreen
    Timer {
        id: usageWarmTimer
        interval: 60000
        repeat: true
        running: DaemonClient.connected && root.warmActive
        onTriggered: root.refreshAgyUsage(false)
    }

    Timer {
        id: postTurnUsageTimer
        interval: 1800
        repeat: false
        onTriggered: root.refreshAgyUsage(true)
    }

    function schedulePostTurnRefresh() {
        postTurnUsageTimer.restart();
    }

    function markReopenAfterLogin() {
        root._reopenAfterLogin = true;
    }

    Component.onCompleted: {
        if (DaemonClient.tokenReady) {
            if (!root._accountLoadedOnce) root.refreshAgyAccount();
            root.refreshAgyUsage(false);
        }
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            if (!root._accountLoadedOnce) {
                root.refreshAgyAccount();
            }
            root.refreshAgyUsage(false);
        }
    }

    // Detects the currently signed-in AGY Google account email via `agy login --status`
    Process {
        id: agyAccountLoader
        command: ["sh", "-c", "agy login --status 2>&1 || true"]
        running: false

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                if (data) agyAccountLoader.collected += data + "\n";
            }
        }

        onExited: {
            const raw = agyAccountLoader.collected || "";
            agyAccountLoader.collected = "";
            root._accountLoadedOnce = true;
            const m = raw.match(/Signed in as\s+([^\s()]+@[^\s()]+)/i);
            root.agyAccountEmail = m ? String(m[1]) : "";
        }
    }

    // Signs out of AGY cleanly and clears cached quota
    Process {
        id: agyLogoutProc
        command: ["sh", "-c", "exec agy logout 2>&1"]
        running: false

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                if (data) agyLogoutProc.collected += data + "\n";
            }
        }

        onExited: (code) => {
            const raw = (agyLogoutProc.collected || "").trim();
            agyLogoutProc.collected = "";
            root.agyAuthBusy = false;
            root.agyAuthLoggingIn = false;
            root.agyAuthUrl = "";
            const cb = root._logoutCallback;
            root._logoutCallback = null;
            if (code === 0) {
                root._clearUsageCache();
                root.agyAccountEmail = "";
                root.agyUsage = null;
                root._lastUsageFetchMs = 0;
                root.agyUsageError = "Signed out — run /login or click Sign in";
                root.agyAuthStatus = "Signed out";
                root.agyAuthError = "";
                DaemonClient.apiRequest("POST", "/api/agy/workers/reset", {}, () => root.refreshAgyAccount(), () => root.refreshAgyAccount());
                if (cb) cb({ ok: true });
            } else {
                const lines = raw.split(/\r?\n/).map(l => l.trim()).filter(l => l.length > 0 && !/^[IWE]\d{4}\s/.test(l));
                root.agyAuthError = lines.length > 0 ? lines[lines.length - 1] : "Logout failed";
                if (cb) cb({ ok: false, error: root.agyAuthError });
            }
        }
    }

    // Signs in / switches Google account using native `agy login`
    Process {
        id: agyLoginProc
        command: ["sh", "-c", "exec agy login 2>&1"]
        running: false

        property int attemptId: 0
        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                const line = data || "";
                agyLoginProc.collected += line + "\n";
                if (root.agyAuthUrl === "") {
                    const m = line.match(/https:\/\/[^\s"'<>]+/);
                    if (m) root.agyAuthUrl = String(m[0]).replace(/[.,)\]]+$/, "");
                }
            }
        }

        onExited: (code) => {
            const raw = agyLoginProc.collected || "";
            agyLoginProc.collected = "";
            if (agyLoginProc.attemptId !== root._loginAttemptId) return;
            const wasCancelled = root._loginCancelled;
            const shouldReopen = root._reopenAfterLogin;
            const cb = root._loginCallback;
            root._loginCancelled = false;
            root._reopenAfterLogin = false;
            root._loginCallback = null;
            root.agyAuthBusy = false;
            root.agyAuthLoggingIn = false;
            root.agyAuthUrl = "";

            if (wasCancelled) {
                root.agyAuthStatus = "";
                root.agyAuthError = "";
                if (cb) cb({ ok: false, cancelled: true });
                return;
            }

            if (code === 0) {
                root._clearUsageCache();
                const em = raw.match(/Signed in as\s+([^\s()]+@[^\s()]+)/i);
                if (em) root.agyAccountEmail = String(em[1]);
                root.agyUsage = null;
                root._lastUsageFetchMs = 0;
                root.agyUsageError = "";
                root.agyAuthError = "";
                root.agyAuthStatus = "Signed in";
                DaemonClient.apiRequest("POST", "/api/agy/workers/reset", {}, () => {
                    root.refreshAgyAccount();
                    root.refreshAgyUsage(true);
                }, () => {
                    root.refreshAgyAccount();
                    root.refreshAgyUsage(true);
                });
                root.loginFlowFinished(shouldReopen);
                if (cb) cb({ ok: true, status: "completed", message: "Signed in" });
            } else {
                const lines = raw.split(/\r?\n/).map(l => l.trim()).filter(l => l.length > 0 && !/^[IWE]\d{4}\s/.test(l));
                const cleanErr = lines.length > 0 ? lines[lines.length - 1] : "Sign-in did not complete";
                root.agyAuthError = cleanErr;
                root.agyAuthStatus = "";
                root.loginFlowFinished(shouldReopen);
                if (cb) cb({ ok: false, error: cleanErr });
            }
        }
    }

    function refreshAgyAccount() {
        if (agyAccountLoader.running) return;
        agyAccountLoader.collected = "";
        agyAccountLoader.running = true;
    }

    function logoutAgyAccount(cb) {
        if (root.agyAuthBusy || agyLogoutProc.running) return;
        root.agyAuthBusy = true;
        root.agyAuthLoggingIn = false;
        root.agyAuthError = "";
        root.agyAuthStatus = "Signing out…";
        root.agyAuthUrl = "";
        root._logoutCallback = cb || null;
        agyLogoutProc.collected = "";
        agyLogoutProc.running = true;
    }

    function startAgyLogin(cb) {
        if (root.agyAuthBusy || agyLoginProc.running) return;
        root._loginAttemptId += 1;
        agyLoginProc.attemptId = root._loginAttemptId;
        root.agyAuthBusy = true;
        root.agyAuthLoggingIn = true;
        root._loginCancelled = false;
        root.agyAuthError = "";
        root.agyAuthUrl = "";
        root.agyAuthStatus = "Finish sign-in in your browser…";
        root._loginCallback = cb || null;
        root._reopenAfterLogin = false;
        agyLoginProc.collected = "";
        agyLoginProc.running = true;
        root.loginStarted();
    }

    function cancelAgyLogin(cb) {
        root._loginAttemptId += 1;
        root._loginCancelled = true;
        root._reopenAfterLogin = false;
        const oldCb = root._loginCallback;
        root._loginCallback = null;
        root.agyAuthBusy = false;
        root.agyAuthLoggingIn = false;
        root.agyAuthUrl = "";
        root.agyAuthError = "";
        root.agyAuthStatus = "";
        if (agyLoginProc.running) agyLoginProc.running = false;
        if (oldCb) oldCb({ ok: false, cancelled: true });
        if (cb) cb({ ok: true });
    }

    function refreshAgyUsage(force) {
        if (root._accountLoadedOnce) root.refreshAgyAccount();
        if (root.agyUsageLoading && !force) return;
        if (!force && root.agyUsage && root._lastUsageFetchMs > 0 && (Date.now() - root._lastUsageFetchMs) < 25000) return;
        root.agyUsageLoading = true;
        root.agyUsageError = "";
        DaemonClient.apiRequest("POST", "/api/agent-usage/refresh", { provider: "agy", force: !!force }, res => {
            root.agyUsageLoading = false;
            if (res && res.usage) {
                root.agyUsage = res.usage;
                root._lastUsageFetchMs = Date.now();
                root._saveUsageCache(res.usage);
            } else {
                root.agyUsageError = (res && res.error) ? String(res.error) : "Could not load quota";
            }
        }, err => {
            root.agyUsageLoading = false;
            root.agyUsageError = String(err || "Usage request failed");
        });
    }
}
