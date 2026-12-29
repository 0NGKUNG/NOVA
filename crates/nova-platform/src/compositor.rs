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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generates_lua_and_conf_hyprland_commands() {
        let lua = HyprlandAdapter::new(HyprConfigMode::Lua);
        assert_eq!(lua.name(), "hyprland");
        assert_eq!(lua.config_mode(), "lua");
        assert_eq!(lua.workspace_focus_cmd("3"), "hl.dsp.focus({ workspace = 3 })");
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
}
