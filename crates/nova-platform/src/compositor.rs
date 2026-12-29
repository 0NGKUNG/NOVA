//! Compositor adapter contract supporting both Hyprland Lua (`hyprland.lua`) and standard
//! `hyprland.conf` dispatch syntax, with a trait boundary ready for future Niri/Sway adapters.

use crate::capabilities::detect_hypr_config_mode;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HyprConfigMode {
    Lua,
    Conf,
}

impl HyprConfigMode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Lua => "lua",
            Self::Conf => "conf",
        }
    }

    pub fn detect() -> Self {
        if detect_hypr_config_mode() == "lua" {
            Self::Lua
        } else {
            Self::Conf
        }
    }
}

pub trait CompositorAdapter: Send + Sync {
    fn name(&self) -> &'static str;
    fn config_mode(&self) -> &'static str;
    fn workspace_focus_cmd(&self, target: &str) -> String;
    fn workspace_move_cmd(&self, target: &str) -> String;
    fn window_close_cmd(&self, address: Option<&str>) -> String;
    fn window_focus_cmd(&self, address: &str) -> String;
    fn cursor_move_cmd(&self, x: i64, y: i64) -> String;
    fn send_shortcut_cmd(&self, mods: &str, key: &str, address: Option<&str>) -> String;
}

pub struct HyprlandAdapter {
    mode: HyprConfigMode,
}

impl HyprlandAdapter {
    pub fn new(mode: HyprConfigMode) -> Self {
        Self { mode }
    }

    pub fn detect() -> Self {
        Self {
            mode: HyprConfigMode::detect(),
        }
    }
}

impl CompositorAdapter for HyprlandAdapter {
    fn name(&self) -> &'static str {
        "hyprland"
    }

    fn config_mode(&self) -> &'static str {
        self.mode.as_str()
    }

    fn workspace_focus_cmd(&self, target: &str) -> String {
        match self.mode {
            HyprConfigMode::Lua => {
                if target.chars().all(|c| c.is_ascii_digit()) {
                    format!("hl.dsp.focus({{ workspace = {target} }})")
                } else {
                    format!("hl.dsp.focus({{ workspace = \"{target}\" }})")
                }
            }
            HyprConfigMode::Conf => format!("workspace {target}"),
        }
    }

    fn workspace_move_cmd(&self, target: &str) -> String {
        match self.mode {
            HyprConfigMode::Lua => {
                if target.chars().all(|c| c.is_ascii_digit()) {
                    format!("hl.dsp.window.move({{ workspace = {target} }})")
                } else {
                    format!("hl.dsp.window.move({{ workspace = \"{target}\" }})")
                }
            }
            HyprConfigMode::Conf => format!("movetoworkspace {target}"),
        }
    }

    fn window_close_cmd(&self, address: Option<&str>) -> String {
        match (self.mode, address) {
            (HyprConfigMode::Lua, None) => "hl.dsp.window.close()".to_string(),
            (HyprConfigMode::Lua, Some(addr)) => {
                format!("hl.dsp.window.close({{ window = \"address:{addr}\" }})")
            }
            (HyprConfigMode::Conf, None) => "killactive".to_string(),
            (HyprConfigMode::Conf, Some(addr)) => format!("closewindow address:{addr}"),
        }
    }

    fn window_focus_cmd(&self, address: &str) -> String {
        match self.mode {
            HyprConfigMode::Lua => format!("hl.dsp.focus({{ window = \"address:{address}\" }})"),
            HyprConfigMode::Conf => format!("focuswindow address:{address}"),
        }
    }

    fn cursor_move_cmd(&self, x: i64, y: i64) -> String {
        match self.mode {
            HyprConfigMode::Lua => format!("hl.dsp.cursor.move({{ x = {x}, y = {y} }})"),
            HyprConfigMode::Conf => format!("movecursor {x} {y}"),
        }
    }

    fn send_shortcut_cmd(&self, mods: &str, key: &str, address: Option<&str>) -> String {
        match (self.mode, address) {
            (HyprConfigMode::Lua, None) => {
                format!("hl.dsp.send_shortcut({{ mods = \"{mods}\", key = \"{key}\" }})")
            }
            (HyprConfigMode::Lua, Some(addr)) => format!(
                "hl.dsp.send_shortcut({{ mods = \"{mods}\", key = \"{key}\", window = \"address:{addr}\" }})"
            ),
            (HyprConfigMode::Conf, None) => format!("sendshortcut {mods}, {key}, activewindow"),
            (HyprConfigMode::Conf, Some(addr)) => {
                format!("sendshortcut {mods}, {key}, address:{addr}")
            }
        }
    }
}

fn dir_short(dir: &str) -> &str {
    let trimmed = dir.trim();
    if trimmed.eq_ignore_ascii_case("left") || trimmed.eq_ignore_ascii_case("l") {
        "l"
    } else if trimmed.eq_ignore_ascii_case("right") || trimmed.eq_ignore_ascii_case("r") {
        "r"
    } else if trimmed.eq_ignore_ascii_case("up") || trimmed.eq_ignore_ascii_case("u") {
        "u"
    } else if trimmed.eq_ignore_ascii_case("down") || trimmed.eq_ignore_ascii_case("d") {
        "d"
    } else {
        trimmed
    }
}

fn lua_table_value<'a>(inner: &'a str, key: &str) -> Option<&'a str> {
    let trimmed = inner.trim().strip_prefix('{')?.strip_suffix('}')?;
    for part in trimmed.split(',') {
        let Some((k, v)) = part.split_once('=') else {
            continue;
        };
        if k.trim() == key {
            let val = v.trim();
            if let Some(unquoted) = val.strip_prefix('"').and_then(|s| s.strip_suffix('"')) {
                return Some(unquoted);
            }
            return Some(val);
        }
    }
    None
}

/// Translates NOVA's `hl.dsp.*(...)` Lua dispatch expressions into `hyprctl` argv.
/// In `HyprConfigMode::Lua`, returns `["dispatch", lua_expr]`.
/// In `HyprConfigMode::Conf`, translates into classic `hyprctl dispatch <dispatcher> [args]`.
pub fn hyprctl_dispatch_args(lua_expr: &str, mode: HyprConfigMode) -> Vec<String> {
    let expr = lua_expr.trim();
    if mode == HyprConfigMode::Lua {
        return vec!["dispatch".to_string(), expr.to_string()];
    }

    let args = |parts: &[&str]| -> Vec<String> {
        let mut out = Vec::with_capacity(parts.len() + 1);
        out.push("dispatch".to_string());
        for p in parts {
            out.push((*p).to_string());
        }
        out
    };

    if let Some(inner) = expr
        .strip_prefix("hl.dsp.window.close(")
        .and_then(|s| s.strip_suffix(')'))
    {
        return match lua_table_value(inner, "window") {
            Some(win) => args(&["closewindow", win]),
            None => args(&["killactive"]),
        };
    }
    if expr == "hl.dsp.window.fullscreen()" {
        return args(&["fullscreen"]);
    }
    if expr == "hl.dsp.window.center()" {
        return args(&["centerwindow"]);
    }
    if expr == "hl.dsp.window.pin()" {
        return args(&["pin"]);
    }
    if expr == "hl.dsp.workspace.swap_monitors()" {
        return args(&["swapactiveworkspaces", "current +1"]);
    }
    if let Some(inner) = expr
        .strip_prefix("hl.dsp.window.float(")
        .and_then(|s| s.strip_suffix(')'))
    {
        return match lua_table_value(inner, "action") {
            Some("set") => args(&["setfloating"]),
            Some("unset") => args(&["settiled"]),
            _ => args(&["togglefloating"]),
        };
    }
    if let Some(inner) = expr
        .strip_prefix("hl.dsp.window.swap(")
        .and_then(|s| s.strip_suffix(')'))
    {
        if let Some(d) = lua_table_value(inner, "direction") {
            return args(&["swapwindow", dir_short(d)]);
        }
    }
    if let Some(inner) = expr
        .strip_prefix("hl.dsp.window.move(")
        .and_then(|s| s.strip_suffix(')'))
    {
        if let Some(ws) = lua_table_value(inner, "workspace") {
            let silent = lua_table_value(inner, "silent") == Some("true");
            let disp = if silent {
                "movetoworkspacesilent"
            } else {
                "movetoworkspace"
            };
            return match lua_table_value(inner, "window") {
                Some(win) => vec![
                    "dispatch".to_string(),
                    disp.to_string(),
                    format!("{ws},{win}"),
                ],
                None => args(&[disp, ws]),
            };
        }
    }
    if let Some(inner) = expr
        .strip_prefix("hl.dsp.focus(")
        .and_then(|s| s.strip_suffix(')'))
    {
        if let Some(d) = lua_table_value(inner, "direction") {
            return args(&["movefocus", dir_short(d)]);
        }
        if let Some(win) = lua_table_value(inner, "window") {
            return args(&["focuswindow", win]);
        }
        if let Some(ws) = lua_table_value(inner, "workspace") {
            return args(&["workspace", ws]);
        }
        if let Some(mon) = lua_table_value(inner, "monitor") {
            return args(&["focusmonitor", mon]);
        }
    }
    if let Some(inner) = expr
        .strip_prefix("hl.dsp.workspace.move(")
        .and_then(|s| s.strip_suffix(')'))
    {
        if let Some(mon) = lua_table_value(inner, "monitor") {
            return match lua_table_value(inner, "workspace") {
                Some(ws) => vec![
                    "dispatch".to_string(),
                    "moveworkspacetomonitor".to_string(),
                    format!("{ws} {mon}"),
                ],
                None => args(&["movecurrentworkspacetomonitor", mon]),
            };
        }
    }
    if let Some(inner) = expr
        .strip_prefix("hl.dsp.layout(")
        .and_then(|s| s.strip_suffix(')'))
    {
        let clean = inner.trim().trim_matches('"');
        if clean == "togglesplit" {
            return args(&["togglesplit"]);
        }
        return args(&["layoutmsg", clean]);
    }
    if let Some(inner) = expr
        .strip_prefix("hl.dsp.cursor.move(")
        .and_then(|s| s.strip_suffix(')'))
    {
        if let (Some(x), Some(y)) = (lua_table_value(inner, "x"), lua_table_value(inner, "y")) {
            return vec![
                "dispatch".to_string(),
                "movecursor".to_string(),
                format!("{x} {y}"),
            ];
        }
    }
    if let Some(inner) = expr
        .strip_prefix("hl.dsp.send_shortcut(")
        .and_then(|s| s.strip_suffix(')'))
    {
        if let (Some(mods), Some(key)) = (
            lua_table_value(inner, "mods"),
            lua_table_value(inner, "key"),
        ) {
            let target = lua_table_value(inner, "window").unwrap_or("activewindow");
            return vec![
                "dispatch".to_string(),
                "sendshortcut".to_string(),
                format!("{mods}, {key}, {target}"),
            ];
        }
    }

    vec!["dispatch".to_string(), expr.to_string()]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generates_lua_and_conf_hyprland_commands() {
        let lua = HyprlandAdapter::new(HyprConfigMode::Lua);
        assert_eq!(lua.name(), "hyprland");
        assert_eq!(lua.config_mode(), "lua");
        assert_eq!(
            lua.workspace_focus_cmd("3"),
            "hl.dsp.focus({ workspace = 3 })"
        );
        assert_eq!(
            lua.workspace_focus_cmd("e+1"),
            "hl.dsp.focus({ workspace = \"e+1\" })"
        );
        assert_eq!(
            lua.window_close_cmd(Some("0xabc")),
            "hl.dsp.window.close({ window = \"address:0xabc\" })"
        );
        assert_eq!(
            lua.cursor_move_cmd(400, 300),
            "hl.dsp.cursor.move({ x = 400, y = 300 })"
        );
        assert_eq!(
            lua.send_shortcut_cmd("CTRL", "w", Some("0xabc")),
            "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"w\", window = \"address:0xabc\" })"
        );

        let conf = HyprlandAdapter::new(HyprConfigMode::Conf);
        assert_eq!(conf.config_mode(), "conf");
        assert_eq!(conf.workspace_focus_cmd("3"), "workspace 3");
        assert_eq!(conf.workspace_move_cmd("2"), "movetoworkspace 2");
        assert_eq!(conf.window_close_cmd(None), "killactive");
        assert_eq!(
            conf.window_close_cmd(Some("0xabc")),
            "closewindow address:0xabc"
        );
        assert_eq!(conf.window_focus_cmd("0xabc"), "focuswindow address:0xabc");
        assert_eq!(conf.cursor_move_cmd(400, 300), "movecursor 400 300");
        assert_eq!(
            conf.send_shortcut_cmd("CTRL", "w", Some("0xabc")),
            "sendshortcut CTRL, w, address:0xabc"
        );
    }

    #[test]
    fn translates_lua_dispatch_expressions_for_conf_mode() {
        let lua_expr = "hl.dsp.cursor.move({ x = 400, y = 300 })";
        assert_eq!(
            hyprctl_dispatch_args(lua_expr, HyprConfigMode::Lua),
            vec!["dispatch", lua_expr]
        );
        assert_eq!(
            hyprctl_dispatch_args(lua_expr, HyprConfigMode::Conf),
            vec!["dispatch", "movecursor", "400 300"]
        );
        assert_eq!(
            hyprctl_dispatch_args("hl.dsp.window.close()", HyprConfigMode::Conf),
            vec!["dispatch", "killactive"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.window.close({ window = \"address:0xabc\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "closewindow", "address:0xabc"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.send_shortcut({ mods = \"CTRL SHIFT\", key = \"t\", window = \"address:0xabc\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "sendshortcut", "CTRL SHIFT, t, address:0xabc"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"w\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "sendshortcut", "CTRL, w, activewindow"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.focus({ direction = \"left\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "movefocus", "l"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.focus({ window = \"address:0x12\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "focuswindow", "address:0x12"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.focus({ workspace = \"e+1\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "workspace", "e+1"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.focus({ monitor = \"HDMI-A-1\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "focusmonitor", "HDMI-A-1"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.window.move({ workspace = 3, silent = true, window = \"address:0x9\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "movetoworkspacesilent", "3,address:0x9"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.window.move({ workspace = 2 })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "movetoworkspace", "2"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.window.swap({ direction = \"right\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "swapwindow", "r"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.window.float({ action = \"toggle\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "togglefloating"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.window.float({ action = \"set\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "setfloating"]
        );
        assert_eq!(
            hyprctl_dispatch_args("hl.dsp.window.fullscreen()", HyprConfigMode::Conf),
            vec!["dispatch", "fullscreen"]
        );
        assert_eq!(
            hyprctl_dispatch_args("hl.dsp.window.center()", HyprConfigMode::Conf),
            vec!["dispatch", "centerwindow"]
        );
        assert_eq!(
            hyprctl_dispatch_args("hl.dsp.window.pin()", HyprConfigMode::Conf),
            vec!["dispatch", "pin"]
        );
        assert_eq!(
            hyprctl_dispatch_args("hl.dsp.layout(\"togglesplit\")", HyprConfigMode::Conf),
            vec!["dispatch", "togglesplit"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.workspace.move({ workspace = 2, monitor = \"HDMI-A-1\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "moveworkspacetomonitor", "2 HDMI-A-1"]
        );
        assert_eq!(
            hyprctl_dispatch_args(
                "hl.dsp.workspace.move({ monitor = \"right\" })",
                HyprConfigMode::Conf
            ),
            vec!["dispatch", "movecurrentworkspacetomonitor", "right"]
        );
        assert_eq!(
            hyprctl_dispatch_args("hl.dsp.workspace.swap_monitors()", HyprConfigMode::Conf),
            vec!["dispatch", "swapactiveworkspaces", "current +1"]
        );
    }
}
