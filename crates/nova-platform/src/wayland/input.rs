//! Native Wayland virtual pointer (`zwlr_virtual_pointer_manager_v1`) and virtual keyboard
//! (`zwp_virtual_keyboard_manager_v1`) input helpers.

use super::{connect_wayland, create_shm_file};
use std::collections::HashMap;
use std::io::Write;
use std::os::fd::AsFd;
use std::thread;
use std::time::{Duration, Instant};
use wayland_client::globals::{registry_queue_init, GlobalListContents};
use wayland_client::protocol::{wl_keyboard, wl_pointer, wl_registry, wl_seat};
use wayland_client::{delegate_noop, Connection, Dispatch, QueueHandle};
use wayland_protocols_misc::zwp_virtual_keyboard_v1::client::{
    zwp_virtual_keyboard_manager_v1, zwp_virtual_keyboard_v1,
};
use wayland_protocols_wlr::virtual_pointer::v1::client::{
    zwlr_virtual_pointer_manager_v1, zwlr_virtual_pointer_v1,
};

/// Linux evdev button codes used by Wayland `wl_pointer::button`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PointerButton {
    Left,
    Right,
    Middle,
}

impl PointerButton {
    pub fn evdev_code(self) -> u32 {
        match self {
            Self::Left => 0x110,
            Self::Right => 0x111,
            Self::Middle => 0x112,
        }
    }
}

/// Converts NOVA `computer_use` scroll deltas (`dy < 0` = down, `dy > 0` = up)
/// into Wayland discrete wheel steps (`+v` = down, `-v` = up).
pub fn nova_scroll_to_wayland_steps(dx: i64, dy: i64) -> Result<(i32, i32), String> {
    if dx == 0 && dy == 0 {
        return Err("Provide non-zero dx or dy for scroll.".to_string());
    }
    if !(-30..=30).contains(&dx) || !(-30..=30).contains(&dy) {
        return Err("Scroll delta must be between -30 and 30.".to_string());
    }
    Ok((dx as i32, (-dy) as i32))
}

struct InputState;

delegate_noop!(InputState: ignore wl_seat::WlSeat);
delegate_noop!(InputState: ignore zwlr_virtual_pointer_manager_v1::ZwlrVirtualPointerManagerV1);
delegate_noop!(InputState: ignore zwlr_virtual_pointer_v1::ZwlrVirtualPointerV1);
delegate_noop!(InputState: ignore zwp_virtual_keyboard_manager_v1::ZwpVirtualKeyboardManagerV1);
delegate_noop!(InputState: ignore zwp_virtual_keyboard_v1::ZwpVirtualKeyboardV1);

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for InputState {
    fn event(
        _state: &mut Self,
        _proxy: &wl_registry::WlRegistry,
        _event: wl_registry::Event,
        _data: &GlobalListContents,
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
    }
}

fn elapsed_ms(start: Instant) -> u32 {
    start.elapsed().as_millis() as u32
}

/// Nudges the pointer +1px then -1px so Chromium/Electron/QtWayland receive genuine enter/motion events.
pub fn pointer_nudge_1px() -> Result<(), String> {
    let conn = connect_wayland()?;
    let (globals, mut event_queue) = registry_queue_init::<InputState>(&conn)
        .map_err(|e| format!("Failed initializing Wayland registry: {e}"))?;
    let qh = event_queue.handle();
    let mgr: zwlr_virtual_pointer_manager_v1::ZwlrVirtualPointerManagerV1 = globals
        .bind(&qh, 1..=2, ())
        .map_err(|e| format!("zwlr_virtual_pointer_manager_v1 unavailable: {e}"))?;
    let mut state = InputState;
    let vp = mgr.create_virtual_pointer(None, &qh, ());
    let start = Instant::now();

    vp.motion(elapsed_ms(start), 1.0, 0.0);
    vp.frame();
    let _ = conn.flush();
    thread::sleep(Duration::from_millis(10));
    vp.motion(elapsed_ms(start), -1.0, 0.0);
    vp.frame();
    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("Wayland virtual pointer nudge failed: {e}"))?;

    vp.destroy();
    mgr.destroy();
    let _ = event_queue.roundtrip(&mut state);
    Ok(())
}

/// Emits one or more mouse clicks via `zwlr_virtual_pointer_v1`.
pub fn pointer_click(
    button: PointerButton,
    repeat: u32,
    hold_ms: u64,
    inter_click_ms: u64,
) -> Result<(), String> {
    let conn = connect_wayland()?;
    let (globals, mut event_queue) = registry_queue_init::<InputState>(&conn)
        .map_err(|e| format!("Failed initializing Wayland registry: {e}"))?;
    let qh = event_queue.handle();
    let mgr: zwlr_virtual_pointer_manager_v1::ZwlrVirtualPointerManagerV1 = globals
        .bind(&qh, 1..=2, ())
        .map_err(|e| format!("zwlr_virtual_pointer_manager_v1 unavailable: {e}"))?;
    let mut state = InputState;
    let vp = mgr.create_virtual_pointer(None, &qh, ());
    let code = button.evdev_code();
    let start = Instant::now();
    let count = repeat.max(1);

    for i in 0..count {
        vp.button(elapsed_ms(start), code, wl_pointer::ButtonState::Pressed);
        vp.frame();
        let _ = conn.flush();
        if hold_ms > 0 {
            thread::sleep(Duration::from_millis(hold_ms));
        }
        vp.button(elapsed_ms(start), code, wl_pointer::ButtonState::Released);
        vp.frame();
        let _ = conn.flush();
        if i + 1 < count && inter_click_ms > 0 {
            thread::sleep(Duration::from_millis(inter_click_ms));
        }
    }

    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("Wayland virtual pointer click failed: {e}"))?;

    vp.destroy();
    mgr.destroy();
    let _ = event_queue.roundtrip(&mut state);
    Ok(())
}

/// Emits wheel scroll events via `zwlr_virtual_pointer_v1` using NOVA's sign convention.
pub fn pointer_scroll(dx: i64, dy: i64) -> Result<(), String> {
    let (wl_h_steps, wl_v_steps) = nova_scroll_to_wayland_steps(dx, dy)?;
    let conn = connect_wayland()?;
    let (globals, mut event_queue) = registry_queue_init::<InputState>(&conn)
        .map_err(|e| format!("Failed initializing Wayland registry: {e}"))?;
    let qh = event_queue.handle();
    let mgr: zwlr_virtual_pointer_manager_v1::ZwlrVirtualPointerManagerV1 = globals
        .bind(&qh, 1..=2, ())
        .map_err(|e| format!("zwlr_virtual_pointer_manager_v1 unavailable: {e}"))?;
    let mut state = InputState;
    let vp = mgr.create_virtual_pointer(None, &qh, ());
    let start = Instant::now();
    let ts = elapsed_ms(start);

    vp.axis_source(wl_pointer::AxisSource::Wheel);
    if wl_v_steps != 0 {
        vp.axis_discrete(
            ts,
            wl_pointer::Axis::VerticalScroll,
            wl_v_steps as f64 * 15.0,
            wl_v_steps,
        );
    }
    if wl_h_steps != 0 {
        vp.axis_discrete(
            ts,
            wl_pointer::Axis::HorizontalScroll,
            wl_h_steps as f64 * 15.0,
            wl_h_steps,
        );
    }
    vp.frame();
    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("Wayland virtual pointer scroll failed: {e}"))?;

    vp.destroy();
    mgr.destroy();
    let _ = event_queue.roundtrip(&mut state);
    Ok(())
}

fn ascii_char_to_xkb_keysym(ch: char) -> Result<&'static str, String> {
    let sym = match ch {
        ' ' => "space",
        '\n' => "Return",
        '\t' => "Tab",
        '!' => "exclam",
        '"' => "quotedbl",
        '#' => "numbersign",
        '$' => "dollar",
        '%' => "percent",
        '&' => "ampersand",
        '\'' => "apostrophe",
        '(' => "parenleft",
        ')' => "parenright",
        '*' => "asterisk",
        '+' => "plus",
        ',' => "comma",
        '-' => "minus",
        '.' => "period",
        '/' => "slash",
        ':' => "colon",
        ';' => "semicolon",
        '<' => "less",
        '=' => "equal",
        '>' => "greater",
        '?' => "question",
        '@' => "at",
        '[' => "bracketleft",
        '\\' => "backslash",
        ']' => "bracketright",
        '^' => "asciicircum",
        '_' => "underscore",
        '`' => "grave",
        '{' => "braceleft",
        '|' => "bar",
        '}' => "braceright",
        '~' => "asciitilde",
        '0' => "0",
        '1' => "1",
        '2' => "2",
        '3' => "3",
        '4' => "4",
        '5' => "5",
        '6' => "6",
        '7' => "7",
        '8' => "8",
        '9' => "9",
        'A'..='Z' | 'a'..='z' => {
            // Static slice avoids allocation and matches XKB keysym names verbatim.
            const LETTERS: &[&str] = &[
                "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P",
                "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z", "a", "b", "c", "d", "e", "f",
                "g", "h", "i", "j", "k", "l", "m", "n", "o", "p", "q", "r", "s", "t", "u", "v",
                "w", "x", "y", "z",
            ];
            let idx = if ch.is_ascii_uppercase() {
                (ch as u8 - b'A') as usize
            } else {
                26 + (ch as u8 - b'a') as usize
            };
            LETTERS[idx]
        }
        other => {
            return Err(format!(
                "Unsupported ASCII character for virtual keyboard: {:?}",
                other
            ));
        }
    };
    Ok(sym)
}

/// Builds a self-contained single-level XKB keymap where every unique ASCII character gets its
/// own unshifted keycode — immune to Thai/EN layout state and Shift modifier races.
/// Returns `(xkb_keymap_string, evdev_keycode_sequence)`.
pub fn build_minimal_ascii_keymap(text: &str) -> Result<(String, Vec<u32>), String> {
    if text.is_empty() {
        return Err("Text cannot be empty.".to_string());
    }
    let mut char_to_evdev: HashMap<char, u32> = HashMap::new();
    let mut keycode_defs = Vec::new();
    let mut symbol_defs = Vec::new();
    let mut sequence = Vec::with_capacity(text.len());
    let mut next_xkb_code: u32 = 9; // evdev = xkb - 8 >= 1

    for ch in text.chars() {
        let evdev = if let Some(&existing) = char_to_evdev.get(&ch) {
            existing
        } else {
            let sym = ascii_char_to_xkb_keysym(ch)?;
            if next_xkb_code > 128 {
                return Err("Too many unique characters for minimal XKB keymap.".to_string());
            }
            let xkb_code = next_xkb_code;
            next_xkb_code += 1;
            let key_name = format!("k{xkb_code:03}");
            keycode_defs.push(format!("    <{key_name}> = {xkb_code};"));
            symbol_defs.push(format!("    key <{key_name}> {{ [ {sym} ] }};"));
            let ev = xkb_code - 8;
            char_to_evdev.insert(ch, ev);
            ev
        };
        sequence.push(evdev);
    }

    let keymap = format!(
        "xkb_keymap {{\n\
         xkb_keycodes \"nova\" {{\n\
         minimum = 8;\n\
         maximum = {};\n\
         {}\n\
         }};\n\
         xkb_types \"nova\" {{ include \"complete\" }};\n\
         xkb_compatibility \"nova\" {{ include \"complete\" }};\n\
         xkb_symbols \"nova\" {{\n\
         {}\n\
         }};\n\
         }};\n",
        next_xkb_code.max(9),
        keycode_defs.join("\n"),
        symbol_defs.join("\n"),
    );

    Ok((keymap, sequence))
}

/// Types ASCII text directly via `zwp_virtual_keyboard_v1` with an isolated XKB keymap.
pub fn keyboard_type_ascii(text: &str) -> Result<(), String> {
    if !text.is_ascii() {
        return Err("keyboard_type_ascii only supports ASCII text.".to_string());
    }
    let (keymap, sequence) = build_minimal_ascii_keymap(text)?;
    let mut keymap_bytes = keymap.into_bytes();
    keymap_bytes.push(0); // trailing NUL expected by libxkbcommon

    let conn = connect_wayland()?;
    let (globals, mut event_queue) = registry_queue_init::<InputState>(&conn)
        .map_err(|e| format!("Failed initializing Wayland registry: {e}"))?;
    let qh = event_queue.handle();
    let seat: wl_seat::WlSeat = globals
        .bind(&qh, 1..=9, ())
        .map_err(|e| format!("wl_seat unavailable: {e}"))?;
    let mgr: zwp_virtual_keyboard_manager_v1::ZwpVirtualKeyboardManagerV1 = globals
        .bind(&qh, 1..=1, ())
        .map_err(|e| format!("zwp_virtual_keyboard_manager_v1 unavailable: {e}"))?;
    let mut state = InputState;
    let vk = mgr.create_virtual_keyboard(&seat, &qh, ());

    let mut file = create_shm_file("nova-keymap", keymap_bytes.len())?;
    file.write_all(&keymap_bytes)
        .map_err(|e| format!("Failed writing XKB keymap memfd: {e}"))?;
    vk.keymap(
        u32::from(wl_keyboard::KeymapFormat::XkbV1),
        file.as_fd(),
        keymap_bytes.len() as u32,
    );
    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("Wayland virtual keyboard keymap failed: {e}"))?;

    let start = Instant::now();
    for evdev in sequence {
        vk.key(elapsed_ms(start), evdev, 1);
        let _ = conn.flush();
        thread::sleep(Duration::from_millis(2));
        vk.key(elapsed_ms(start), evdev, 0);
        let _ = conn.flush();
        thread::sleep(Duration::from_millis(2));
    }

    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("Wayland virtual keyboard typing failed: {e}"))?;

    vk.destroy();
    let _ = event_queue.roundtrip(&mut state);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_nova_scroll_sign_to_wayland_convention() {
        // NOVA dy=-8 means scroll DOWN -> Wayland VerticalScroll +8
        assert_eq!(nova_scroll_to_wayland_steps(0, -8).unwrap(), (0, 8));
        // NOVA dy=+5 means scroll UP -> Wayland VerticalScroll -5
        assert_eq!(nova_scroll_to_wayland_steps(2, 5).unwrap(), (2, -5));
        assert!(nova_scroll_to_wayland_steps(0, 0).is_err());
        assert!(nova_scroll_to_wayland_steps(0, 31).is_err());
    }

    #[test]
    fn builds_minimal_ascii_keymap_and_deduplicates_keys() {
        let (km, seq) = build_minimal_ascii_keymap("Hi Hi!\n").unwrap();
        assert!(km.contains("xkb_keymap"));
        assert!(km.contains("[ H ]"));
        assert!(km.contains("[ i ]"));
        assert!(km.contains("[ space ]"));
        assert!(km.contains("[ exclam ]"));
        assert!(km.contains("[ Return ]"));
        // Length matches input chars and repeats reuse the same evdev codes
        assert_eq!(seq.len(), 7);
        assert_eq!(seq[0], seq[3]); // 'H'
        assert_eq!(seq[1], seq[4]); // 'i'
        assert!(build_minimal_ascii_keymap("").is_err());
        assert!(build_minimal_ascii_keymap("สวัสดี").is_err());
    }

    #[test]
    fn maps_pointer_buttons_to_evdev_codes() {
        assert_eq!(PointerButton::Left.evdev_code(), 0x110);
        assert_eq!(PointerButton::Right.evdev_code(), 0x111);
        assert_eq!(PointerButton::Middle.evdev_code(), 0x112);
    }
}
