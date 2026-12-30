//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "./config"
import "./services"
import "./modules/bar"
import "./modules/island"
import "./modules/settings"
import "./modules/capture"
import "./modules/overview"
import "./modules/wallpaper"

// NOVA Shell Entry Point: Thin bootstrap composing TopBar, IslandHost, and IPC
ShellRoot {
    id: root

    // Guarantee only one `qs -c nova` instance runs (newer launch gracefully retires older ones)
    Process {
        id: singleInstanceGuard
        running: true
        command: [
            "python3", "-c",
            "import os, re, signal, subprocess\n" +
            "me = os.getppid()\n" +
            "def start_time(pid):\n" +
            "    try:\n" +
            "        raw = open(f'/proc/{pid}/stat').read()\n" +
            "        return int(raw.rsplit(')', 1)[1].split()[19])\n" +
            "    except Exception:\n" +
            "        return None\n" +
            "my_st = start_time(me)\n" +
            "if my_st is None: raise SystemExit(0)\n" +
            "out = subprocess.check_output(['qs', 'list', '-c', 'nova'], text=True, stderr=subprocess.DEVNULL)\n" +
            "for m in re.finditer(r'Process ID:\\s*(\\d+)', out):\n" +
            "    pid = int(m.group(1))\n" +
            "    if pid == me: continue\n" +
            "    st = start_time(pid)\n" +
            "    if st is None: continue\n" +
            "    if st < my_st or (st == my_st and pid < me):\n" +
            "        try: os.kill(pid, signal.SIGTERM)\n" +
            "        except OSError: pass\n"
        ]
    }

    // 0. Native WlrLayer.Background Wallpaper Renderer (0 external wallpaper daemons)
    Variants {
        model: (WallpaperService.effectiveUrl.length > 0 || WallpaperService.effectiveSolidBlack) ? Quickshell.screens : []

        WallpaperLayer {
            required property var modelData
            screen: modelData
        }
    }

    // 1. Optional continuous floating bar (per-monitor fullscreen hiding without recreating all monitors)
    Variants {
        model: Config.enableTopBar ? Quickshell.screens : []

        TopBar {
            required property var modelData
            screen: modelData
        }
    }

    property bool _testFullscreenOverride: false
    readonly property bool islandWanted: Config.enableBuiltinIsland && (!(DesktopService.fullscreenActive || root._testFullscreenOverride) || IslandState.open || CaptureService.phase !== "idle" || WallpaperService.pickerOpen)
    property bool islandMounted: true

    Component.onCompleted: {
        root.islandMounted = root.islandWanted;
        TaskMonitor.ensureRunning();
        LockService.ensureStandby();
    }

    onIslandWantedChanged: {
        if (root.islandWanted) {
            fullscreenUnloadTimer.stop();
            root.islandMounted = true;
        } else {
            fullscreenUnloadTimer.restart();
        }
    }

    Timer {
        id: fullscreenUnloadTimer
        interval: 330
        repeat: false
        onTriggered: {
            if (!root.islandWanted) {
                root.islandMounted = false;
            }
        }
    }

    // 2. Special Overlay NOVA Island (flows up into top bezel on fullscreen, then unloads for direct scanout)
    LazyLoader {
        id: islandLoader
        active: root.islandMounted

        NovaIslandWindow {
            visible: true
            hiddenForFullscreen: !root.islandWanted
            screen: {
                const fm = Hyprland.focusedMonitor;
                const list = Quickshell.screens;
                if (fm) {
                    for (let i = 0; i < list.length; i++) {
                        if (list[i].name === fm.name) return list[i];
                    }
                }
                return list.length > 0 ? list[0] : null;
            }
        }
    }

    // 3. Cross-service coordinator (hardware signals -> UI state)
    ShellCoordinator {}

    // 4. IPC handler & state snapshotter
    IslandIpc {
        islandLoader: islandLoader
        shellRoot: root
    }

    // 5. Lazy Standalone Settings Window (0 MB RAM when closed)
    LazyLoader {
        id: settingsLoader
        active: IslandState.settingsOpen

        NovaSettingsWindow {
            onCloseRequested: IslandState.closeSettings()
        }
    }

    // 6. Lazy Full-Screen Capture Selection Overlay (0 MB RAM when idle)
    LazyLoader {
        id: captureOverlayLoader
        active: CaptureService.phase === "picking" || CaptureService.phase === "capturing"

        CaptureOverlayWindow {}
    }

    // 7. Lazy Native Screenshot Annotator (0 MB RAM when idle, zero satty dependency)
    LazyLoader {
        id: annotateLoader
        active: CaptureService.annotating

        CaptureAnnotateWindow {}
    }

    // 8. Lazy Visual Workspace Overview (0 MB RAM when idle; stays mounted briefly for exit wave)
    property bool overviewMounted: IslandState.overviewOpen

    Connections {
        target: IslandState
        function onOverviewOpenChanged() {
            if (IslandState.overviewOpen) {
                overviewUnloadTimer.stop();
                root.overviewMounted = true;
            } else {
                overviewUnloadTimer.restart();
            }
        }
    }

    Timer {
        id: overviewUnloadTimer
        interval: 355
        repeat: false
        onTriggered: {
            if (!IslandState.overviewOpen) {
                root.overviewMounted = false;
            }
        }
    }

    LazyLoader {
        id: overviewLoader
        active: root.overviewMounted

        WorkspaceOverviewWindow {}
    }

    // 9. Fail-closed LazyLoader health watchdog (auto-closes & logs fault if an overlay fails to load)
    Timer {
        id: overlayHealthTimer
        interval: 250
        repeat: false
        onTriggered: {
            if (settingsLoader.active && !settingsLoader.loading && settingsLoader.item === null) {
                FaultGuard.reportFault("settings", "LazyLoader failed to instantiate NovaSettingsWindow", "auto_closed");
                IslandState.closeSettings();
            }
            if (captureOverlayLoader.active && !captureOverlayLoader.loading && captureOverlayLoader.item === null) {
                FaultGuard.reportFault("capture-overlay", "LazyLoader failed to instantiate CaptureOverlayWindow", "auto_closed");
                CaptureService.cancel();
            }
            if (annotateLoader.active && !annotateLoader.loading && annotateLoader.item === null) {
                FaultGuard.reportFault("annotate", "LazyLoader failed to instantiate CaptureAnnotateWindow", "auto_closed");
                CaptureService.cancel();
            }
            if (overviewLoader.active && !overviewLoader.loading && overviewLoader.item === null) {
                FaultGuard.reportFault("overview", "LazyLoader failed to instantiate WorkspaceOverviewWindow", "auto_closed");
                IslandState.closeOverview();
            }
        }
    }

    Connections {
        target: IslandState
        function onSettingsOpenChanged() {
            if (IslandState.settingsOpen) overlayHealthTimer.restart();
        }
        function onOverviewOpenChanged() {
            if (IslandState.overviewOpen) overlayHealthTimer.restart();
        }
    }

    Connections {
        target: CaptureService
        function onPhaseChanged() {
            if (CaptureService.phase === "picking" || CaptureService.phase === "capturing") {
                overlayHealthTimer.restart();
            }
        }
        function onAnnotatingChanged() {
            if (CaptureService.annotating) overlayHealthTimer.restart();
        }
    }
}
