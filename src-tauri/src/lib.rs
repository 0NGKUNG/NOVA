pub mod agy_admin;
pub mod agy_hooks;
pub mod agents;
pub mod chat;
pub mod codex_hooks;
pub mod codex_admin;
pub mod claude_admin;
pub mod dev_tools;
pub mod models;
pub mod risk;
pub mod server;
pub mod shelf;
pub mod state;
pub mod system_tools;

use serde::{Deserialize, Serialize};
use state::AppCore;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{
    AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, State, WebviewUrl, WebviewWindow,
    WebviewWindowBuilder,
};

/// Maximum transparent stage size so NOVA never resizes its Win32/WebView2 swapchain
/// during expand or collapse — completely eliminating start/end DWM resize shutter,
/// while leaving room beside the centered Island for right-docked panels (clamped to monitor width).
pub const STAGE_W: f64 = 1600.0;
pub const STAGE_H: f64 = 690.0;

pub fn compute_effective_stage_width(mon_logical_w: f64) -> f64 {
    if !mon_logical_w.is_finite() || mon_logical_w <= 0.0 {
        return STAGE_W;
    }
    STAGE_W.min(mon_logical_w).max(1.0)
}
const NEAR_ZONE_PX: f64 = 240.0;
/// Distance (logical px) at which the folded pill starts magnetically swelling toward the cursor.
const MAGNET_ZONE_PX: f64 = 72.0;

#[derive(Clone, Copy, Debug, Default, PartialEq, Deserialize)]
pub struct IslandHitRect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

#[derive(Clone, Copy, Debug)]
pub struct CachedWindowOrigin {
    pub px: f64,
    pub py: f64,
    pub scale: f64,
}

#[derive(Clone, Copy, Serialize)]
pub struct IslandPointerEvent {
    pub inside: bool,
    pub on_main: bool,
    pub fullscreen: bool,
    pub x: f64,
    pub y: f64,
    /// 0.0 (far) → 1.0 (touching the island silhouette) within `MAGNET_ZONE_PX`.
    pub proximity: f64,
}

pub struct IslandStageState {
    pub is_expanded: AtomicBool,
    pub is_revealed: AtomicBool,
    pub rect: Mutex<IslandHitRect>,
    pub extra_rects: Mutex<Vec<IslandHitRect>>,
    pub last_rect_seq: AtomicU64,
    pub last_exp_seq: AtomicU64,
    pub win_origin: Mutex<CachedWindowOrigin>,
    pub ignoring: AtomicBool,
}

pub fn hit_test_island_stage(
    lx: f64,
    ly: f64,
    main_rect: IslandHitRect,
    extra_rects: &[IslandHitRect],
    is_expanded: bool,
) -> (bool, bool) {
    // Strictly match ONLY the exact rendered island silhouette (`main_rect`) whether folded or
    // expanded — zero top/bottom bezel cushion and zero horizontal padding!
    let on_main = main_rect.w > 0.0
        && main_rect.h > 0.0
        && lx >= main_rect.x
        && lx <= main_rect.x + main_rect.w
        && ly >= main_rect.y
        && ly <= main_rect.y + main_rect.h;
    let on_extra = is_expanded
        && extra_rects.iter().any(|er| {
            er.w > 0.0
                && er.h > 0.0
                && lx >= er.x
                && lx <= er.x + er.w
                && ly >= er.y
                && ly <= er.y + er.h
        });
    (on_main || on_extra, on_main)
}

impl IslandStageState {
    pub fn new() -> Self {
        let init_w = 166.0;
        let init_h = 34.0;
        let init_rect = IslandHitRect {
            x: (STAGE_W - init_w) * 0.5,
            y: 8.0,
            w: init_w,
            h: init_h,
        };

        Self {
            is_expanded: AtomicBool::new(false),
            is_revealed: AtomicBool::new(false),
            rect: Mutex::new(init_rect),
            extra_rects: Mutex::new(Vec::new()),
            last_rect_seq: AtomicU64::new(0),
            last_exp_seq: AtomicU64::new(0),
            win_origin: Mutex::new(CachedWindowOrigin {
                px: 0.0,
                py: 0.0,
                scale: 1.0,
            }),
            ignoring: AtomicBool::new(true),
        }
    }
}

fn atomic_set_window_bounds(win: &WebviewWindow, px: i32, py: i32, pw: i32, ph: i32, show: bool) {
    #[cfg(windows)]
    {
        use windows::Win32::Foundation::HWND;
        use windows::Win32::UI::WindowsAndMessaging::{
            SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE, SWP_SHOWWINDOW,
        };
        if let Ok(raw_hwnd) = win.hwnd() {
            let hwnd = HWND(raw_hwnd.0 as *mut core::ffi::c_void);
            let flags = if show {
                SWP_NOACTIVATE | SWP_SHOWWINDOW
            } else {
                SWP_NOACTIVATE
            };
            unsafe {
                let _ = SetWindowPos(
                    hwnd,
                    HWND_TOPMOST,
                    px,
                    py,
                    pw.max(1),
                    ph.max(1),
                    flags,
                );
            }
            return;
        }
    }

    let _ = win.set_size(PhysicalSize::new(pw.max(1) as u32, ph.max(1) as u32));
    let _ = win.set_position(PhysicalPosition::new(px, py));
    if show {
        let _ = win.show();
    }
}

fn show_island_no_activate(app: &AppHandle, stage: &Arc<IslandStageState>) {
    stage.is_revealed.store(true, Ordering::SeqCst);
    let Some(win) = app.get_webview_window("island") else {
        return;
    };
    let _ = win.show();
    #[cfg(windows)]
    {
        let win_for_top = win.clone();
        let _ = app.run_on_main_thread(move || {
            use windows::Win32::Foundation::HWND;
            use windows::Win32::UI::WindowsAndMessaging::{
                SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_SHOWWINDOW,
            };
            if let Ok(raw_hwnd) = win_for_top.hwnd() {
                let hwnd = HWND(raw_hwnd.0 as *mut core::ffi::c_void);
                unsafe {
                    let _ = SetWindowPos(
                        hwnd,
                        HWND_TOPMOST,
                        0,
                        0,
                        0,
                        0,
                        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW,
                    );
                }
            }
        });
    }
}

#[cfg(windows)]
fn cursor_physical() -> Option<(f64, f64)> {
    use windows::Win32::Foundation::POINT;
    use windows::Win32::UI::WindowsAndMessaging::GetCursorPos;

    unsafe {
        let mut pt = POINT::default();
        if GetCursorPos(&mut pt).is_ok() {
            return Some((pt.x as f64, pt.y as f64));
        }
    }
    None
}

#[cfg(not(windows))]
fn cursor_physical() -> Option<(f64, f64)> {
    None
}

#[cfg(windows)]
fn island_live_fullscreen(win: Option<&WebviewWindow>) -> bool {
    use windows::Win32::Foundation::HWND;
    use windows::Win32::Graphics::Gdi::{MonitorFromWindow, MONITOR_DEFAULTTONEAREST};
    let target_mon = win.and_then(|w| w.hwnd().ok()).map(|raw| unsafe {
        let hwnd = HWND(raw.0 as *mut core::ffi::c_void);
        MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST)
    });
    system_tools::is_foreground_fullscreen_on_monitor(target_mon)
}

#[cfg(not(windows))]
fn island_live_fullscreen(_win: Option<&WebviewWindow>) -> bool {
    false
}

pub fn should_reassert_island_topmost(
    is_revealed: bool,
    is_fullscreen: bool,
    suppress_fullscreen: bool,
    missing_or_covered: bool,
) -> bool {
    is_revealed && missing_or_covered && !(is_fullscreen && suppress_fullscreen)
}

#[cfg(windows)]
fn is_island_missing_topmost_or_covered(hwnd: windows::Win32::Foundation::HWND) -> bool {
    use windows::Win32::UI::WindowsAndMessaging::{
        GetClassNameW, GetForegroundWindow, GetWindow, GetWindowLongW, IsWindowVisible,
        GWL_EXSTYLE, GW_HWNDPREV, WS_EX_TOPMOST,
    };

    unsafe {
        if !IsWindowVisible(hwnd).as_bool() {
            return false;
        }
        let ex_style = GetWindowLongW(hwnd, GWL_EXSTYLE) as u32;
        if (ex_style & WS_EX_TOPMOST.0) == 0 {
            return true;
        }

        let fg = GetForegroundWindow();
        if fg.0.is_null() || fg == hwnd {
            return false;
        }

        let mut cls_buf = [0u16; 128];
        let cls_len = GetClassNameW(fg, &mut cls_buf) as usize;
        let cls = String::from_utf16_lossy(&cls_buf[..cls_len]);
        if matches!(
            cls.as_str(),
            "Shell_TrayWnd"
                | "Shell_SecondaryTrayWnd"
                | "Progman"
                | "WorkerW"
                | "Windows.UI.Core.CoreWindow"
                | "XamlExplorerHostIslandWindow"
        ) {
            return false;
        }

        let mut cur = hwnd;
        for _ in 0..24 {
            let Ok(prev) = GetWindow(cur, GW_HWNDPREV) else {
                break;
            };
            if prev.0.is_null() {
                break;
            }
            if prev == fg {
                return true;
            }
            cur = prev;
        }

        false
    }
}

#[cfg(windows)]
fn reassert_island_topmost(app: &AppHandle) {
    let Some(win) = app.get_webview_window("island") else {
        return;
    };
    let _ = app.run_on_main_thread(move || {
        use windows::Win32::Foundation::HWND;
        use windows::Win32::UI::WindowsAndMessaging::{
            SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSENDCHANGING,
            SWP_NOSIZE,
        };
        if let Ok(raw_hwnd) = win.hwnd() {
            let hwnd = HWND(raw_hwnd.0 as *mut core::ffi::c_void);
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
            }
        }
    });
}

#[cfg(not(windows))]
fn reassert_island_topmost(_app: &AppHandle) {}

pub fn apply_island_capture_exclusion(app: &AppHandle, exclude: bool) {
    let Some(win) = app.get_webview_window("island") else {
        return;
    };
    #[cfg(windows)]
    {
        let _ = app.run_on_main_thread(move || {
            use windows::Win32::Foundation::HWND;
            use windows::Win32::UI::WindowsAndMessaging::{
                SetWindowDisplayAffinity, WDA_EXCLUDEFROMCAPTURE, WDA_NONE,
            };
            if let Ok(raw_hwnd) = win.hwnd() {
                let hwnd = HWND(raw_hwnd.0 as *mut core::ffi::c_void);
                let affinity = if exclude {
                    WDA_EXCLUDEFROMCAPTURE
                } else {
                    WDA_NONE
                };
                unsafe {
                    let _ = SetWindowDisplayAffinity(hwnd, affinity);
                }
            }
        });
    }
    #[cfg(not(windows))]
    let _ = (win, exclude);
}

#[tauri::command]
fn set_island_capture_exclusion(app: AppHandle, exclude: bool) -> Result<(), String> {
    apply_island_capture_exclusion(&app, exclude);
    Ok(())
}

/// Adaptive zero-overhead Win32 cursor hit-tester:
/// Keeps the transparent stage window 100% click-through (`WS_EX_TRANSPARENT`) everywhere
/// outside the live animated pill/island silhouette (`rect` + open popover `extra_rects`),
/// so the OS window never needs to resize on expand or collapse.
fn spawn_island_hit_tester(app: AppHandle, stage: Arc<IslandStageState>, core: AppCore) {
    std::thread::spawn(move || {
        let mut was_inside: Option<bool> = None;
        let mut was_on_main: Option<bool> = None;
        let mut was_magnet = false;
        let mut ticks: u32 = 0;
        let mut sleep_ms: u64 = 32;
        let mut last_folded_hover_sync = Instant::now();
        let mut last_pointer_emit = Instant::now();
        let mut last_phys: (f64, f64) = (f64::MIN, f64::MIN);
        let mut last_cursor_move = Instant::now();
        let mut cached_fullscreen = false;
        let mut last_fullscreen_check = Instant::now() - Duration::from_secs(5);
        let mut last_topmost_check = Instant::now() - Duration::from_secs(5);
        let mut last_topmost_reassert = Instant::now() - Duration::from_secs(5);

        loop {
            std::thread::sleep(Duration::from_millis(sleep_ms));

            ticks = ticks.wrapping_add(1);
            if ticks == 1 || ticks % 20 == 0 {
                if let Some(win) = app.get_webview_window("island") {
                    if let Ok(origin) = win.outer_position() {
                        let scale = win.scale_factor().unwrap_or(1.0).max(0.25);
                        *stage.win_origin.lock().unwrap() = CachedWindowOrigin {
                            px: origin.x as f64,
                            py: origin.y as f64,
                            scale,
                        };
                    }
                }
            }

            let Some((cx, cy)) = cursor_physical() else {
                sleep_ms = 50;
                continue;
            };

            let cursor_moved = (cx - last_phys.0).abs() >= 1.0 || (cy - last_phys.1).abs() >= 1.0;
            if cursor_moved {
                last_phys = (cx, cy);
                last_cursor_move = Instant::now();
            }

            let origin = *stage.win_origin.lock().unwrap();
            let lx = (cx - origin.px) / origin.scale;
            let ly = (cy - origin.py) / origin.scale;

            let r = *stage.rect.lock().unwrap();
            let is_exp = stage.is_expanded.load(Ordering::Relaxed);
            let (on_island, on_main, near_extra) = {
                let extras = stage.extra_rects.lock().unwrap();
                let (inside_any, inside_main) = hit_test_island_stage(lx, ly, r, &extras, is_exp);
                let near_any_extra = is_exp
                    && extras.iter().any(|er| {
                        er.w > 0.0
                            && er.h > 0.0
                            && lx >= er.x - NEAR_ZONE_PX
                            && lx <= er.x + er.w + NEAR_ZONE_PX
                            && ly >= er.y - NEAR_ZONE_PX
                            && ly <= er.y + er.h + NEAR_ZONE_PX
                    });
                (inside_any, inside_main, near_any_extra)
            };

            let near_island = near_extra
                || (lx >= r.x - NEAR_ZONE_PX
                    && lx <= r.x + r.w + NEAR_ZONE_PX
                    && ly >= r.y - NEAR_ZONE_PX
                    && ly <= r.y + r.h + NEAR_ZONE_PX);

            let dx = if lx < r.x {
                r.x - lx
            } else if lx > r.x + r.w {
                lx - (r.x + r.w)
            } else {
                0.0
            };
            let dy = if ly < r.y {
                r.y - ly
            } else if ly > r.y + r.h {
                ly - (r.y + r.h)
            } else {
                0.0
            };
            let proximity = if r.w > 0.0 {
                (1.0 - (dx * dx + dy * dy).sqrt() / MAGNET_ZONE_PX).clamp(0.0, 1.0)
            } else {
                0.0
            };
            let in_magnet = proximity > 0.0;
            let magnet_transition = in_magnet != was_magnet;
            was_magnet = in_magnet;

            let active_motion = last_cursor_move.elapsed() < Duration::from_millis(320);
            sleep_ms = if on_island || near_island || active_motion {
                14
            } else {
                40
            };

            let should_ignore = !on_island;
            if stage.ignoring.swap(should_ignore, Ordering::Relaxed) != should_ignore {
                if let Some(win) = app.get_webview_window("island") {
                    let _ = win.set_ignore_cursor_events(should_ignore);
                }
            }

            let hover_heartbeat_ms = if is_exp { 240 } else { 90 };
            let folded_hover_sync = on_island
                && last_folded_hover_sync.elapsed() >= Duration::from_millis(hover_heartbeat_ms);
            if folded_hover_sync {
                last_folded_hover_sync = Instant::now();
            }

            let emit_interval = if on_island || near_island {
                Duration::from_millis(16)
            } else {
                Duration::from_millis(33)
            };
            let pointer_tracking = cursor_moved && last_pointer_emit.elapsed() >= emit_interval;
            if pointer_tracking {
                last_pointer_emit = Instant::now();
            }

            let pointer_transition = was_inside != Some(on_island);
            if pointer_transition {
                was_inside = Some(on_island);
            }
            let main_transition = was_on_main != Some(on_main);
            if main_transition {
                was_on_main = Some(on_main);
            }
            if pointer_transition
                || main_transition
                || folded_hover_sync
                || pointer_tracking
                || magnet_transition
            {
                let island_win = app.get_webview_window("island");
                let fullscreen = if on_island
                    || near_island
                    || last_fullscreen_check.elapsed() >= Duration::from_millis(450)
                {
                    cached_fullscreen = island_live_fullscreen(island_win.as_ref());
                    last_fullscreen_check = Instant::now();
                    cached_fullscreen
                } else {
                    cached_fullscreen
                };
                if let Some(win) = island_win {
                    let _ = win.emit(
                        "nova-island-pointer",
                        IslandPointerEvent {
                            inside: on_island,
                            on_main,
                            fullscreen,
                            x: lx,
                            y: ly,
                            proximity,
                        },
                    );
                }
            }

            let want_topmost_check = last_topmost_check.elapsed() >= Duration::from_millis(350)
                || ((on_island || in_magnet)
                    && last_topmost_reassert.elapsed() >= Duration::from_millis(350));
            if want_topmost_check {
                last_topmost_check = Instant::now();
                let is_revealed = stage.is_revealed.load(Ordering::Relaxed);
                if is_revealed {
                    #[cfg(windows)]
                    {
                        if let Some(win) = app.get_webview_window("island") {
                            let missing_or_covered = win
                                .hwnd()
                                .ok()
                                .map(|raw| {
                                    is_island_missing_topmost_or_covered(
                                        windows::Win32::Foundation::HWND(
                                            raw.0 as *mut core::ffi::c_void,
                                        ),
                                    )
                                })
                                .unwrap_or(false);
                            if missing_or_covered {
                                if last_fullscreen_check.elapsed() >= Duration::from_millis(350) {
                                    cached_fullscreen = island_live_fullscreen(Some(&win));
                                    last_fullscreen_check = Instant::now();
                                }
                                let suppress_fullscreen =
                                    core.inner.lock().unwrap().settings.suppress_fullscreen;
                                if should_reassert_island_topmost(
                                    is_revealed,
                                    cached_fullscreen,
                                    suppress_fullscreen,
                                    missing_or_covered,
                                ) {
                                    reassert_island_topmost(&app);
                                    last_topmost_reassert = Instant::now();
                                }
                            }
                        }
                    }
                }
            }
        }
    });
}

#[tauri::command]
fn set_island_passthrough(
    app: AppHandle,
    stage: State<'_, Arc<IslandStageState>>,
    ignore: bool,
) -> Result<(), String> {
    if let Some(win) = app.get_webview_window("island") {
        stage.ignoring.store(ignore, Ordering::Relaxed);
        win.set_ignore_cursor_events(ignore)
            .map_err(|e| e.to_string())?;
    }
    Ok(())
}

#[tauri::command]
async fn set_island_rect(
    stage: State<'_, Arc<IslandStageState>>,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    expanded: Option<bool>,
    extra_rects: Option<Vec<IslandHitRect>>,
    seq: Option<u64>,
) -> Result<(), String> {
    if let Some(incoming_seq) = seq {
        let mut cur = stage.last_rect_seq.load(Ordering::Acquire);
        loop {
            if incoming_seq < cur {
                return Ok(());
            }
            match stage.last_rect_seq.compare_exchange_weak(
                cur,
                incoming_seq,
                Ordering::AcqRel,
                Ordering::Acquire,
            ) {
                Ok(_) => break,
                Err(actual) => cur = actual,
            }
        }
    }
    if x.is_finite() && y.is_finite() && w.is_finite() && h.is_finite() {
        *stage.rect.lock().unwrap() = IslandHitRect { x, y, w, h };
    }
    if let Some(exp) = expanded {
        stage.is_expanded.store(exp, Ordering::Release);
    }
    let mut extras = stage.extra_rects.lock().unwrap();
    extras.clear();
    if stage.is_expanded.load(Ordering::Acquire) {
        if let Some(list) = extra_rects {
            for er in list {
                if er.x.is_finite()
                    && er.y.is_finite()
                    && er.w.is_finite()
                    && er.h.is_finite()
                    && er.w > 0.0
                    && er.h > 0.0
                {
                    extras.push(er);
                }
            }
        }
    }
    Ok(())
}

fn place_stage_window(
    app: &AppHandle,
    stage: &Arc<IslandStageState>,
    show: bool,
) -> Result<(), String> {
    let Some(win) = app.get_webview_window("island") else {
        return Ok(());
    };

    let mon = win
        .primary_monitor()
        .map_err(|e| e.to_string())?
        .or_else(|| win.available_monitors().ok().and_then(|m| m.into_iter().next()));

    let Some(mon) = mon else {
        return Ok(());
    };

    let scale = mon.scale_factor().max(0.25);
    let mon_pos = mon.position();
    let mon_size = mon.size();

    let top_inset = {
        let inset = mon.work_area().position.y - mon_pos.y;
        if (0..200).contains(&inset) {
            inset
        } else {
            0
        }
    };

    let mon_logical_w = (mon_size.width as f64) / scale;
    let effective_stage_w = compute_effective_stage_width(mon_logical_w);
    let pw = ((((effective_stage_w * scale).round() as i32) + 1) & !1).min(mon_size.width as i32);
    let ph = (STAGE_H * scale).round() as i32;
    let pad_top = (2.0 * scale).round() as i32 + top_inset;

    let px = mon_pos.x + ((mon_size.width as i32) - pw) / 2;
    let py = mon_pos.y + pad_top;

    if stage.last_rect_seq.load(Ordering::Acquire) == 0 {
        let mut init_r = stage.rect.lock().unwrap();
        init_r.x = ((pw as f64 / scale) - init_r.w) * 0.5;
    }

    *stage.win_origin.lock().unwrap() = CachedWindowOrigin {
        px: px as f64,
        py: py as f64,
        scale,
    };

    atomic_set_window_bounds(&win, px, py, pw, ph, show);
    if show {
        stage.is_revealed.store(true, Ordering::SeqCst);
        let _ = win.show();
    }
    Ok(())
}

#[tauri::command]
async fn set_island_expanded(
    app: AppHandle,
    stage: State<'_, Arc<IslandStageState>>,
    core: State<'_, AppCore>,
    expanded: bool,
    seq: Option<u64>,
) -> Result<(), String> {
    let mut accept_exp = true;
    if let Some(incoming_seq) = seq {
        let mut cur = stage.last_exp_seq.load(Ordering::Acquire);
        loop {
            if incoming_seq < cur {
                accept_exp = false;
                break;
            }
            match stage.last_exp_seq.compare_exchange_weak(
                cur,
                incoming_seq,
                Ordering::AcqRel,
                Ordering::Acquire,
            ) {
                Ok(_) => break,
                Err(actual) => cur = actual,
            }
        }
    }
    if accept_exp {
        stage.is_expanded.store(expanded, Ordering::Relaxed);
        if expanded {
            let suppress_fullscreen = core.inner.lock().unwrap().settings.suppress_fullscreen;
            let island_win = app.get_webview_window("island");
            let is_fullscreen = island_live_fullscreen(island_win.as_ref());
            if should_reassert_island_topmost(
                stage.is_revealed.load(Ordering::Relaxed),
                is_fullscreen,
                suppress_fullscreen,
                true,
            ) {
                reassert_island_topmost(&app);
            }
        } else {
            stage.extra_rects.lock().unwrap().clear();
        }
    }
    Ok(())
}

static IS_QUITTING: AtomicBool = AtomicBool::new(false);
static HUB_CREATING: AtomicBool = AtomicBool::new(false);

struct FlagResetGuard<'a>(&'a AtomicBool);
impl Drop for FlagResetGuard<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::SeqCst);
    }
}

fn bring_window_to_front(win: &WebviewWindow) {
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
            let hwnd = HWND(raw_hwnd.0 as *mut core::ffi::c_void);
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
fn get_ipc_token(core: State<'_, AppCore>) -> String {
    core.inner.lock().unwrap().ipc_token.clone()
}

#[tauri::command]
fn focus_island_window(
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
                let hwnd = HWND(raw_hwnd.0 as *mut core::ffi::c_void);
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
async fn show_or_create_hub_window(app: AppHandle) -> Result<(), String> {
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
        tauri::WindowEvent::CloseRequested { api, .. } => {
            if !IS_QUITTING.load(Ordering::SeqCst) {
                api.prevent_close();
                let _ = hub_for_events.hide();
                let _ = hub_for_events.set_always_on_top(false);
                reassert_island_topmost(&app_for_hub_events);
            }
        }
        _ => {}
    });

    bring_window_to_front(&hub);
    Ok(())
}

fn spawn_show_hub_window(app: AppHandle) {
    tauri::async_runtime::spawn(async move {
        let _ = show_or_create_hub_window(app).await;
    });
}

#[tauri::command]
async fn show_hub_window(app: AppHandle) -> Result<(), String> {
    show_or_create_hub_window(app).await
}

#[tauri::command]
fn reveal_island_window(
    app: AppHandle,
    stage: State<'_, Arc<IslandStageState>>,
) -> Result<(), String> {
    show_island_no_activate(&app, &stage);
    Ok(())
}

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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum WakeOutcome {
    NotRunning,
    WokeExisting,
    ExistingUnresponsive,
}

fn try_wake_existing_instance() -> WakeOutcome {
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

    let token_path = agy_hooks::nova_data_dir().join("ipc.token");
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

fn terminate_unresponsive_nova_instances() {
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
            set_island_passthrough,
            set_island_rect,
            set_island_expanded,
            set_island_capture_exclusion,
            get_ipc_token,
            focus_island_window,
            show_hub_window,
            reveal_island_window,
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
                win.on_window_event(move |event| {
                    if let tauri::WindowEvent::Focused(false) = event {
                        if focus_stage.is_revealed.load(Ordering::Relaxed) {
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
                    }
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

#[cfg(test)]
mod island_hit_tests {
    use super::{
        compute_effective_stage_width, hit_test_island_stage, should_reassert_island_topmost,
        IslandHitRect, STAGE_W,
    };

    #[test]
    fn hit_test_without_modal_only_matches_main_island() {
        let main = IslandHitRect {
            x: 30.0,
            y: 8.0,
            w: 840.0,
            h: 188.0,
        };
        assert_eq!(hit_test_island_stage(200.0, 100.0, main, &[], true), (true, true));
        assert_eq!(hit_test_island_stage(200.0, 220.0, main, &[], true), (false, false));
    }

    #[test]
    fn hit_test_with_modal_below_includes_modal_without_capturing_empty_side_area() {
        let main = IslandHitRect {
            x: 30.0,
            y: 8.0,
            w: 840.0,
            h: 188.0,
        };
        let modal = IslandHitRect {
            x: 590.0,
            y: 196.0,
            w: 254.0,
            h: 196.0,
        };
        assert_eq!(
            hit_test_island_stage(200.0, 100.0, main, &[modal], true),
            (true, true)
        );
        assert_eq!(
            hit_test_island_stage(700.0, 290.0, main, &[modal], true),
            (true, false)
        );
        assert_eq!(
            hit_test_island_stage(250.0, 290.0, main, &[modal], true),
            (false, false)
        );
        assert_eq!(
            hit_test_island_stage(700.0, 410.0, main, &[modal], true),
            (false, false)
        );
        assert_eq!(
            hit_test_island_stage(700.0, 290.0, main, &[modal], false),
            (false, false)
        );

        let folded_pill = IslandHitRect {
            x: 362.0,
            y: 8.0,
            w: 176.0,
            h: 38.0,
        };
        assert_eq!(
            hit_test_island_stage(450.0, 1.0, folded_pill, &[], false),
            (false, false),
            "Gap above folded pill (y < 8) is outside the island and must NOT trigger hover"
        );
        assert_eq!(
            hit_test_island_stage(450.0, 7.9, folded_pill, &[], false),
            (false, false),
            "1px above folded pill top border must NOT trigger hover"
        );
        assert_eq!(
            hit_test_island_stage(360.0, 24.0, folded_pill, &[], false),
            (false, false),
            "2px left of folded pill border must NOT trigger hover"
        );
        assert_eq!(
            hit_test_island_stage(540.0, 24.0, folded_pill, &[], false),
            (false, false),
            "2px right of folded pill border must NOT trigger hover"
        );
        assert_eq!(
            hit_test_island_stage(450.0, 47.0, folded_pill, &[], false),
            (false, false),
            "1px below folded pill bottom border must NOT trigger hover"
        );
        assert_eq!(
            hit_test_island_stage(450.0, 8.0, folded_pill, &[], false),
            (true, true),
            "Exact top border of folded pill triggers hover cleanly and remains inside when expanded"
        );
    }

    #[test]
    fn effective_stage_width_clamps_to_monitor_width() {
        assert_eq!(compute_effective_stage_width(2560.0), STAGE_W);
        assert_eq!(compute_effective_stage_width(1920.0), STAGE_W);
        assert_eq!(compute_effective_stage_width(1536.0), 1536.0);
        assert_eq!(compute_effective_stage_width(1280.0), 1280.0);
        assert_eq!(compute_effective_stage_width(0.0), STAGE_W);
    }

    #[test]
    fn reassert_topmost_respects_reveal_state_and_fullscreen_suppression() {
        assert!(!should_reassert_island_topmost(false, false, true, true));
        assert!(!should_reassert_island_topmost(true, false, true, false));
        assert!(should_reassert_island_topmost(true, false, true, true));
        assert!(!should_reassert_island_topmost(true, true, true, true));
        assert!(should_reassert_island_topmost(true, true, false, true));
    }
}
