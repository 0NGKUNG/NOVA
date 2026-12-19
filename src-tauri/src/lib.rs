pub(crate) mod admin_common;
pub(crate) mod agy_admin;
pub(crate) mod agy_hooks;
pub(crate) mod agents;
pub(crate) mod chat;
pub(crate) mod codex_hooks;
pub(crate) mod fs_utils;
pub(crate) mod codex_admin;
pub(crate) mod claude_admin;
pub(crate) mod claude_hooks;
pub(crate) mod dev_tools;
pub(crate) mod models;
pub(crate) mod risk;
pub(crate) mod server;
pub(crate) mod shelf;
pub(crate) mod state;
pub(crate) mod system_tools;
#[cfg(feature = "desktop")]
mod island_window;
#[cfg(feature = "desktop")]
mod window_lifecycle;

#[cfg(feature = "desktop")]
use island_window::{
    apply_island_capture_exclusion, island_live_fullscreen, place_stage_window,
    reassert_island_topmost, should_reassert_island_topmost, show_island_no_activate,
    spawn_island_hit_tester, IslandStageState,
};
use state::AppCore;
#[cfg(feature = "desktop")]
use std::sync::atomic::Ordering;
#[cfg(feature = "desktop")]
use std::sync::{Arc, Mutex};
#[cfg(feature = "desktop")]
use std::time::Duration;
#[cfg(feature = "desktop")]
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
#[cfg(feature = "desktop")]
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
#[cfg(feature = "desktop")]
use tauri::Manager;
#[cfg(feature = "desktop")]
use window_lifecycle::{
    spawn_show_hub_window, terminate_unresponsive_nova_instances, try_wake_existing_instance,
    WakeOutcome, IS_QUITTING,
};

pub fn run_headless() {
    let rt = tokio::runtime::Runtime::new().expect("tokio runtime");
    rt.block_on(async {
        let core = AppCore::new();
        let _ = agy_hooks::sync_hook_binary();
        core.start_background_loops();
        println!(
            "NOVA Core Engine listening on http://127.0.0.1:{}",
            state::CORE_PORT
        );
        server::start_core_http_server(core, None).await;
    });
}

#[cfg(windows)]
pub fn has_interactive_shell_desktop() -> bool {
    use windows::core::PCWSTR;
    use windows::Win32::UI::WindowsAndMessaging::FindWindowW;
    const SHELL_TRAY: &[u16] = &[
        b'S' as u16, b'h' as u16, b'e' as u16, b'l' as u16, b'l' as u16, b'_' as u16,
        b'T' as u16, b'r' as u16, b'a' as u16, b'y' as u16, b'W' as u16, b'n' as u16,
        b'd' as u16, 0,
    ];
    unsafe {
        FindWindowW(PCWSTR(SHELL_TRAY.as_ptr()), PCWSTR::null())
            .map(|h| !h.0.is_null())
            .unwrap_or(false)
    }
}

#[cfg(not(windows))]
pub fn has_interactive_shell_desktop() -> bool {
    true
}

#[cfg(feature = "desktop")]
pub fn run() {
    if std::env::args().any(|a| a == "--headless") {
        run_headless();
        return;
    }

    #[cfg(windows)]
    {
        const LOW_LATENCY_FLAGS: &str = "--autoplay-policy=no-user-gesture-required --disable-background-timer-throttling --disable-renderer-backgrounding --disable-backgrounding-occluded-windows --disable-features=CalculateNativeWinOcclusion,IntensiveWakeUpThrottling";
        let merged = match std::env::var("WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS") {
            Ok(existing) if !existing.trim().is_empty() => format!("{existing} {LOW_LATENCY_FLAGS}"),
            _ => LOW_LATENCY_FLAGS.to_string(),
        };
        std::env::set_var("WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS", merged);
    }

    match try_wake_existing_instance() {
        WakeOutcome::WokeExisting => return,
        WakeOutcome::ExistingUnresponsive => terminate_unresponsive_nova_instances(),
        WakeOutcome::NotRunning => {}
    }

    let core = AppCore::new();
    let bind_addr = std::net::SocketAddr::from(([127, 0, 0, 1], state::CORE_PORT));

    let prebound_listener = match std::net::TcpListener::bind(bind_addr) {
        Ok(l) => l,
        Err(_) => {
            if try_wake_existing_instance() == WakeOutcome::WokeExisting {
                return;
            }
            terminate_unresponsive_nova_instances();
            match std::net::TcpListener::bind(bind_addr) {
                Ok(l) => l,
                Err(_) => return,
            }
        }
    };
    let prebound_slot = Arc::new(Mutex::new(Some(prebound_listener)));
    let _ = agy_hooks::sync_hook_binary();

    let stage_state = Arc::new(IslandStageState::new());

    tauri::Builder::default()
        .manage(core.clone())
        .manage(stage_state.clone())
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![
            island_window::set_island_passthrough,
            island_window::set_island_rect,
            island_window::set_island_expanded,
            window_lifecycle::get_ipc_token,
            window_lifecycle::focus_island_window,
            window_lifecycle::show_hub_window,
            window_lifecycle::reveal_island_window,
            island_window::start_shelf_drag,
        ])
        .setup(move |app| {
            let ping_handle = app.handle().clone();
            *core.ui_liveness.lock().unwrap() = Some(Arc::new(move || {
                let (tx, rx) = tokio::sync::oneshot::channel();
                let _ = ping_handle.run_on_main_thread(move || {
                    let _ = tx.send(());
                });
                rx
            }));

            let server_core = core.clone();
            let wake_handle = app.handle().clone();
            let wake_stage = stage_state.clone();
            let mut wake_rx = core.events_tx.subscribe();
            tauri::async_runtime::spawn(async move {
                while let Ok(ev) = wake_rx.recv().await {
                    let ev_type = ev.get("type").and_then(|v| v.as_str());
                    if ev_type == Some("window_wake") {
                        let _ = place_stage_window(&wake_handle, &wake_stage, true);
                        show_island_no_activate(&wake_handle, &wake_stage);
                    } else if ev_type == Some("settings_updated") {
                        if let Some(hide) = ev.get("hideInScreenShares").and_then(|v| v.as_bool()) {
                            apply_island_capture_exclusion(&wake_handle, hide);
                        }
                    }
                }
            });

            let listener_for_srv = prebound_slot.lock().unwrap().take();
            tauri::async_runtime::spawn(async move {
                server_core.start_background_loops();
                server::start_core_http_server(server_core, listener_for_srv).await;
            });

            let handle = app.handle().clone();
            if let Some(win) = handle.get_webview_window("island") {
                let _ = win.set_ignore_cursor_events(true);
                let init_hide_shares = core.inner.lock().unwrap().settings.hide_in_screen_shares;
                apply_island_capture_exclusion(&handle, init_hide_shares);
                let focus_handle = handle.clone();
                let focus_stage = stage_state.clone();
                let focus_core = core.clone();
                win.on_window_event(move |event| match event {
                    tauri::WindowEvent::ScaleFactorChanged { .. } => {
                        let _ = place_stage_window(&focus_handle, &focus_stage, false);
                    }
                    tauri::WindowEvent::Focused(false)
                        if focus_stage.is_revealed.load(Ordering::Relaxed) => {
                            let suppress_fullscreen =
                                focus_core.inner.lock().unwrap().settings.suppress_fullscreen;
                            let island_win = focus_handle.get_webview_window("island");
                            let is_fullscreen = island_live_fullscreen(island_win.as_ref());
                            if should_reassert_island_topmost(
                                true,
                                is_fullscreen,
                                suppress_fullscreen,
                                true,
                            ) {
                                reassert_island_topmost(&focus_handle);
                            }
                        }
                    _ => {}
                });
            }
            let _ = place_stage_window(&handle, &stage_state, false);
            let fallback_reveal = handle.clone();
            let fallback_stage = stage_state.clone();
            tauri::async_runtime::spawn(async move {
                tokio::time::sleep(Duration::from_millis(1600)).await;
                if !fallback_stage.is_revealed.load(Ordering::SeqCst) {
                    show_island_no_activate(&fallback_reveal, &fallback_stage);
                }
            });
            spawn_island_hit_tester(handle.clone(), stage_state.clone(), core.clone());

            if std::env::args().any(|a| a == "--hub" || a == "--settings") {
                spawn_show_hub_window(handle.clone());
            }

            // Minimal Windows System Tray Menu
            let open_hub =
                MenuItem::with_id(app, "open_hub", "Open NOVA Settings", true, None::<&str>)?;
            let toggle_island =
                MenuItem::with_id(app, "toggle_island", "Show Dynamic Island", true, None::<&str>)?;
            let sep = PredefinedMenuItem::separator(app)?;
            let quit = MenuItem::with_id(app, "quit", "Quit NOVA", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&open_hub, &toggle_island, &sep, &quit])?;

            if let Some(icon) = app.default_window_icon().cloned() {
                let _tray = TrayIconBuilder::new()
                    .icon(icon)
                    .tooltip("NOVA")
                    .menu(&menu)
                    .on_menu_event(|app, ev| match ev.id().as_ref() {
                        "open_hub" => {
                            spawn_show_hub_window(app.clone());
                        }
                        "toggle_island" => {
                            show_island_no_activate(app, &app.state::<Arc<IslandStageState>>());
                        }
                        "quit" => {
                            IS_QUITTING.store(true, Ordering::SeqCst);
                            app.state::<AppCore>().shutdown_warm_workers();
                            app.exit(0);
                        }
                        _ => {}
                    })
                    .on_tray_icon_event(|tray, event| {
                        if let TrayIconEvent::Click {
                            button: MouseButton::Left,
                            button_state: MouseButtonState::Up,
                            ..
                        } = event
                        {
                            spawn_show_hub_window(tray.app_handle().clone());
                        }
                    })
                    .build(app)?;
            }

            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("error while building NOVA Tauri application")
        .run(|app, event| {
            if let tauri::RunEvent::Exit = event {
                app.state::<AppCore>().shutdown_warm_workers();
            }
        });
}

