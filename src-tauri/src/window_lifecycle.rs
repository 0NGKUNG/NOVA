//! Hub (Settings) window lifecycle, focus restoration, single-instance wake, and lockup cleanup.

use crate::fs_utils;
use crate::has_interactive_shell_desktop;
use crate::island_window::{
    cursor_physical, hit_test_island_stage, island_live_fullscreen, place_stage_window,
    reassert_island_topmost, show_island_no_activate, IslandStageState,
};
use crate::state::{self, AppCore};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tauri::{AppHandle, Manager, State, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

pub(crate) static IS_QUITTING: AtomicBool = AtomicBool::new(false);
pub(crate) static HUB_CREATING: AtomicBool = AtomicBool::new(false);

pub(crate) struct FlagResetGuard<'a>(&'a AtomicBool);
impl Drop for FlagResetGuard<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::SeqCst);
    }
}

pub(crate) fn bring_window_to_front(win: &WebviewWindow) {
    let _ = win.show();
    let _ = win.unminimize();
    // Settings is foregroundable but stays in the normal Z-order band, below the Island.
    let _ = win.set_always_on_top(false);
    #[cfg(windows)]
    {
        use windows::Win32::Foundation::HWND;
        use windows::Win32::UI::WindowsAndMessaging::{
            BringWindowToTop, IsIconic, SetForegroundWindow, ShowWindow, SW_RESTORE, SW_SHOW,
        };
        if let Ok(raw_hwnd) = win.hwnd() {
            let hwnd = HWND(raw_hwnd.0);
            unsafe {
                if IsIconic(hwnd).as_bool() {
                    let _ = ShowWindow(hwnd, SW_RESTORE);
                } else {
                    let _ = ShowWindow(hwnd, SW_SHOW);
                }
                let _ = BringWindowToTop(hwnd);
                let _ = SetForegroundWindow(hwnd);
            }
        }
    }
    let _ = win.set_focus();
}

#[tauri::command]
pub(crate) fn get_ipc_token(core: State<'_, AppCore>) -> String {
    core.inner.lock().unwrap().ipc_token.clone()
}

#[tauri::command]
pub(crate) fn focus_island_window(
    app: AppHandle,
    stage: State<'_, Arc<IslandStageState>>,
) -> Result<(), String> {
    if let Some(win) = app.get_webview_window("island") {
        if island_live_fullscreen(Some(&win)) {
            return Ok(());
        }
        if let Some((cx, cy)) = cursor_physical() {
            let origin = *stage.win_origin.lock().unwrap();
            let lx = (cx - origin.px) / origin.scale;
            let ly = (cy - origin.py) / origin.scale;
            let r = *stage.rect.lock().unwrap();
            let extras = stage.extra_rects.lock().unwrap();
            let is_exp = stage.is_expanded.load(Ordering::Relaxed);
            let (inside, _) = hit_test_island_stage(lx, ly, r, &extras, is_exp);
            if inside {
                stage.ignoring.store(false, Ordering::Relaxed);
                let _ = win.set_ignore_cursor_events(false);
            }
        }
        #[cfg(windows)]
        {
            use windows::Win32::Foundation::HWND;
            use windows::Win32::UI::WindowsAndMessaging::{
                SetForegroundWindow, SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE,
                SWP_NOSENDCHANGING, SWP_NOSIZE,
            };
            if let Ok(raw_hwnd) = win.hwnd() {
                let hwnd = HWND(raw_hwnd.0);
                unsafe {
                    let _ = SetWindowPos(
                        hwnd,
                        HWND_TOPMOST,
                        0,
                        0,
                        0,
                        0,
                        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOSENDCHANGING,
                    );
                    let _ = SetForegroundWindow(hwnd);
                }
            }
        }
        let _ = win.set_focus();
    }
    Ok(())
}

/// Creates or focuses the NOVA Settings window OFF the Win32 main thread.
/// Calling `WebviewWindowBuilder::build()` on the main thread deadlocks WebView2 on Windows.
pub(crate) async fn show_or_create_hub_window(app: AppHandle) -> Result<(), String> {
    if let Some(hub) = app.get_webview_window("hub") {
        bring_window_to_front(&hub);
        return Ok(());
    }

    if HUB_CREATING.swap(true, Ordering::SeqCst) {
        return Ok(());
    }
    let _guard = FlagResetGuard(&HUB_CREATING);

    let app_for_build = app.clone();
    let hub = tokio::task::spawn_blocking(move || {
        WebviewWindowBuilder::new(
            &app_for_build,
            "hub",
            WebviewUrl::App("index.html?surface=hub".into()),
        )
        .title("NOVA — Settings")
        .inner_size(1220.0, 820.0)
        .min_inner_size(960.0, 660.0)
        .resizable(true)
        .decorations(true)
        .transparent(false)
        .disable_drag_drop_handler()
        .center()
        .visible(true)
        .focused(true)
        .build()
        .map_err(|e| e.to_string())
    })
    .await
    .map_err(|e| e.to_string())??;

    let hub_for_events = hub.clone();
    let app_for_hub_events = app.clone();
    hub.on_window_event(move |event| match event {
        tauri::WindowEvent::Focused(focused) => {
            let _ = hub_for_events.set_always_on_top(false);
            if !*focused {
                reassert_island_topmost(&app_for_hub_events);
            }
        }
        tauri::WindowEvent::CloseRequested { api, .. }
            if !IS_QUITTING.load(Ordering::SeqCst) => {
                api.prevent_close();
                let _ = hub_for_events.hide();
                let _ = hub_for_events.set_always_on_top(false);
                reassert_island_topmost(&app_for_hub_events);
            }
        _ => {}
    });

    bring_window_to_front(&hub);
    Ok(())
}

pub(crate) fn spawn_show_hub_window(app: AppHandle) {
    tauri::async_runtime::spawn(async move {
        let _ = show_or_create_hub_window(app).await;
    });
}

#[tauri::command]
pub(crate) async fn show_hub_window(app: AppHandle) -> Result<(), String> {
    show_or_create_hub_window(app).await
}

#[tauri::command]
pub(crate) fn reveal_island_window(
    app: AppHandle,
    stage: State<'_, Arc<IslandStageState>>,
) -> Result<(), String> {
    let _ = place_stage_window(&app, &stage, false);
    show_island_no_activate(&app, &stage);
    Ok(())
}


#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum WakeOutcome {
    NotRunning,
    WokeExisting,
    ExistingUnresponsive,
}

pub(crate) fn try_wake_existing_instance() -> WakeOutcome {
    use std::io::{Read, Write};
    use std::net::{SocketAddr, TcpStream};

    let addr = SocketAddr::from(([127, 0, 0, 1], state::CORE_PORT));
    let Ok(mut stream) = TcpStream::connect_timeout(&addr, Duration::from_millis(220)) else {
        return WakeOutcome::NotRunning;
    };

    #[cfg(windows)]
    unsafe {
        use windows::Win32::UI::WindowsAndMessaging::{AllowSetForegroundWindow, ASFW_ANY};
        let _ = AllowSetForegroundWindow(ASFW_ANY);
    }

    let token_path = fs_utils::nova_data_dir().join("ipc.token");
    let token = std::fs::read_to_string(token_path)
        .map(|s| s.trim().to_string())
        .unwrap_or_default();

    let _ = stream.set_write_timeout(Some(Duration::from_millis(500)));
    let _ = stream.set_read_timeout(Some(Duration::from_millis(1200)));
    let req = format!(
        "POST /api/window/wake HTTP/1.1\r\nHost: 127.0.0.1:{}\r\nOrigin: http://tauri.localhost\r\nContent-Type: application/json\r\nX-Nova-Token: {token}\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{{}}",
        state::CORE_PORT
    );
    if stream.write_all(req.as_bytes()).is_err() {
        return WakeOutcome::ExistingUnresponsive;
    }
    let mut buf = [0u8; 512];
    match stream.read(&mut buf) {
        Ok(n) if n > 0 => {
            let resp = String::from_utf8_lossy(&buf[..n]);
            if resp.starts_with("HTTP/1.1 200") || resp.starts_with("HTTP/1.0 200") {
                if has_interactive_shell_desktop()
                    && resp.contains("\"interactiveDesktop\":false")
                {
                    return WakeOutcome::ExistingUnresponsive;
                }
                WakeOutcome::WokeExisting
            } else {
                WakeOutcome::ExistingUnresponsive
            }
        }
        _ => WakeOutcome::ExistingUnresponsive,
    }
}

pub(crate) fn terminate_unresponsive_nova_instances() {
    let my_pid = std::process::id();
    let mut sys = sysinfo::System::new();
    sys.refresh_processes(sysinfo::ProcessesToUpdate::All, true);
    let mut killed_any = false;
    for (pid, proc_info) in sys.processes() {
        let p = pid.as_u32();
        if p == my_pid || p <= 4 {
            continue;
        }
        let name = proc_info.name().to_string_lossy();
        if name.eq_ignore_ascii_case("nova.exe") || name.eq_ignore_ascii_case("nova") {
            let _ = proc_info.kill();
            killed_any = true;
        }
    }
    if killed_any {
        std::thread::sleep(Duration::from_millis(350));
    }
}

