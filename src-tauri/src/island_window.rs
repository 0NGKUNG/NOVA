//! Transparent Dynamic Island stage window geometry, Windows Z-order, capture exclusion, and cursor hit-testing.

use crate::state::AppCore;
use crate::system_tools;
use serde::{Deserialize, Serialize};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, State, WebviewWindow};

pub const STAGE_W: f64 = 1600.0;
pub const STAGE_H: f64 = 690.0;

pub fn compute_effective_stage_width(mon_logical_w: f64) -> f64 {
    if !mon_logical_w.is_finite() || mon_logical_w <= 0.0 {
        return STAGE_W;
    }
    STAGE_W.min(mon_logical_w).max(1.0)
}

pub fn compute_centered_stage_bounds(
    mon_pos_x: i32,
    mon_pos_y: i32,
    mon_width: i32,
    scale: f64,
    top_inset: i32,
) -> (i32, i32, i32, i32) {
    let safe_scale = if scale.is_finite() && scale > 0.0 {
        scale.max(0.25)
    } else {
        1.0
    };
    let safe_mon_w = mon_width.max(1);
    let mon_logical_w = (safe_mon_w as f64) / safe_scale;
    let effective_stage_w = compute_effective_stage_width(mon_logical_w);
    let mut pw = ((((effective_stage_w * safe_scale).round() as i32) + 1) & !1)
        .min(safe_mon_w)
        .max(1);
    if pw < safe_mon_w && ((safe_mon_w - pw) & 1) != 0 {
        if pw > 2 {
            pw -= 1;
        } else {
            pw += 1;
        }
    }
    let ph = (STAGE_H * safe_scale).round() as i32;
    let pad_top = (2.0 * safe_scale).round() as i32 + top_inset;
    let px = mon_pos_x + (safe_mon_w - pw) / 2;
    let py = mon_pos_y + pad_top;
    (px, py, pw, ph)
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
    pub dragging_out: AtomicBool,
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
            dragging_out: AtomicBool::new(false),
        }
    }
}

pub(crate) fn atomic_set_window_bounds(win: &WebviewWindow, px: i32, py: i32, pw: i32, ph: i32, show: bool) {
    #[cfg(windows)]
    {
        use windows::Win32::Foundation::HWND;
        use windows::Win32::UI::WindowsAndMessaging::{
            SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE, SWP_SHOWWINDOW,
        };
        if let Ok(raw_hwnd) = win.hwnd() {
            let hwnd = HWND(raw_hwnd.0);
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

pub(crate) fn show_island_no_activate(app: &AppHandle, stage: &Arc<IslandStageState>) {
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
                let hwnd = HWND(raw_hwnd.0);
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
pub(crate) fn cursor_physical() -> Option<(f64, f64)> {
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
pub(crate) fn cursor_physical() -> Option<(f64, f64)> {
    None
}

#[cfg(windows)]
pub(crate) fn island_live_fullscreen(win: Option<&WebviewWindow>) -> bool {
    use windows::Win32::Foundation::HWND;
    use windows::Win32::Graphics::Gdi::{MonitorFromWindow, MONITOR_DEFAULTTONEAREST};
    let target_mon = win.and_then(|w| w.hwnd().ok()).map(|raw| unsafe {
        let hwnd = HWND(raw.0);
        MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST)
    });
    system_tools::is_foreground_fullscreen_on_monitor(target_mon)
}

#[cfg(not(windows))]
pub(crate) fn island_live_fullscreen(_win: Option<&WebviewWindow>) -> bool {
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
pub(crate) fn is_island_missing_topmost_or_covered(hwnd: windows::Win32::Foundation::HWND) -> bool {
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
pub(crate) fn reassert_island_topmost(app: &AppHandle) {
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
            }
        }
    });
}

#[cfg(not(windows))]
pub(crate) fn reassert_island_topmost(_app: &AppHandle) {}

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
                let hwnd = HWND(raw_hwnd.0);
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
pub(crate) async fn start_shelf_drag(
    app: AppHandle,
    stage: State<'_, Arc<IslandStageState>>,
    ids: Vec<String>,
) -> Result<bool, String> {
    let payload = crate::shelf::resolve_shelf_drag_payload(&ids)?;
    let Some(win) = app.get_webview_window("island") else {
        return Err("Island window not found".to_string());
    };

    #[cfg(windows)]
    let raw_hwnd = win
        .hwnd()
        .map_err(|e| format!("Failed reading Island window handle: {e}"))?
        .0 as isize;
    #[cfg(not(windows))]
    let raw_hwnd: isize = 0;

    stage.dragging_out.store(true, Ordering::Release);
    stage.ignoring.store(true, Ordering::Release);
    let _ = win.set_ignore_cursor_events(true);

    let (tx, rx) = tokio::sync::oneshot::channel();
    let drag_handle = app.clone();
    let schedule_res = drag_handle.run_on_main_thread(move || {
        let res = crate::shelf::perform_native_shelf_drag(raw_hwnd, payload);
        let _ = tx.send(res);
    });
    if let Err(e) = schedule_res {
        stage.dragging_out.store(false, Ordering::Release);
        return Err(format!("Failed scheduling native drag: {e}"));
    }

    let result = rx
        .await
        .map_err(|_| "Native drag handler dropped unexpectedly".to_string())?;
    stage.dragging_out.store(false, Ordering::Release);
    result
}

/// Adaptive zero-overhead Win32 cursor hit-tester:
/// Keeps the transparent stage window 100% click-through (`WS_EX_TRANSPARENT`) everywhere
/// outside the live animated pill/island silhouette (`rect` + open popover `extra_rects`),
/// so the OS window never needs to resize on expand or collapse.
pub(crate) fn spawn_island_hit_tester(app: AppHandle, stage: Arc<IslandStageState>, core: AppCore) {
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
        let mut last_recenter_dispatch = Instant::now() - Duration::from_secs(5);

        loop {
            std::thread::sleep(Duration::from_millis(sleep_ms));

            ticks = ticks.wrapping_add(1);
            if ticks == 1 || ticks.is_multiple_of(20) {
                if let Some(win) = app.get_webview_window("island") {
                    if let Ok(origin) = win.outer_position() {
                        let scale = win.scale_factor().unwrap_or(1.0).max(0.25);
                        *stage.win_origin.lock().unwrap() = CachedWindowOrigin {
                            px: origin.x as f64,
                            py: origin.y as f64,
                            scale,
                        };
                        if !stage.dragging_out.load(Ordering::Acquire)
                            && stage.is_revealed.load(Ordering::Relaxed)
                            && last_recenter_dispatch.elapsed() >= Duration::from_millis(500)
                        {
                            if let Ok(Some(mon)) = win
                                .primary_monitor()
                                .or_else(|_| win.available_monitors().map(|m| m.into_iter().next()))
                            {
                                let mon_scale = mon.scale_factor().max(0.25);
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
                                let (target_px, target_py, target_pw, _) =
                                    compute_centered_stage_bounds(
                                        mon_pos.x,
                                        mon_pos.y,
                                        mon_size.width as i32,
                                        mon_scale,
                                        top_inset,
                                    );
                                let cur_pw = win
                                    .outer_size()
                                    .map(|s| s.width as i32)
                                    .unwrap_or(target_pw);
                                if (origin.x - target_px).abs() >= 2
                                    || (origin.y - target_py).abs() >= 2
                                    || (cur_pw - target_pw).abs() >= 2
                                {
                                    last_recenter_dispatch = Instant::now();
                                    let recenter_app = app.clone();
                                    let recenter_stage = stage.clone();
                                    let _ = app.run_on_main_thread(move || {
                                        let _ = place_stage_window(
                                            &recenter_app,
                                            &recenter_stage,
                                            false,
                                        );
                                    });
                                }
                            }
                        }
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

            let should_ignore = stage.dragging_out.load(Ordering::Acquire) || !on_island;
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
                                            raw.0,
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
pub(crate) fn set_island_passthrough(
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
#[allow(clippy::too_many_arguments)] // Tauri IPC command: one parameter per JSON field.
pub(crate) async fn set_island_rect(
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

pub(crate) fn place_stage_window(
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

    let (px, py, pw, ph) = compute_centered_stage_bounds(
        mon_pos.x,
        mon_pos.y,
        mon_size.width as i32,
        scale,
        top_inset,
    );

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
pub(crate) async fn set_island_expanded(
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


#[cfg(test)]
mod island_hit_tests {
    use super::{
        compute_centered_stage_bounds, compute_effective_stage_width, hit_test_island_stage,
        should_reassert_island_topmost, IslandHitRect, STAGE_W,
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

    #[test]
    fn centered_stage_bounds_aligns_stage_center_to_monitor_center() {
        for (mon_x, mon_w, scale) in [
            (0, 2880, 2.0),
            (0, 1920, 1.0),
            (0, 1920, 1.25),
            (0, 2560, 1.25),
            (0, 2560, 1.5),
            (0, 1366, 1.0),
            (1920, 2560, 1.25),
        ] {
            let (px, py, pw, _ph) = compute_centered_stage_bounds(mon_x, 0, mon_w, scale, 0);
            assert!(pw >= 1 && pw <= mon_w);
            assert!(py >= 2);
            let mon_center_2x = (mon_x as i64) * 2 + (mon_w as i64);
            let stage_center_2x = (px as i64) * 2 + (pw as i64);
            assert!(
                (stage_center_2x - mon_center_2x).abs() <= 1,
                "stage center {stage_center_2x}/2 drifted from monitor center {mon_center_2x}/2 for mon_w={mon_w}, scale={scale}"
            );
            if pw < mon_w {
                assert_eq!((mon_w - pw) & 1, 0, "margins must match for mon_w={mon_w}, scale={scale}");
            }
        }
    }
}

