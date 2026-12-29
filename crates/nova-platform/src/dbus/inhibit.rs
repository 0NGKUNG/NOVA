//! Native `org.freedesktop.login1.Manager.Inhibit` idle lock holding an `OwnedFd`.
//! Replaces spawning `systemd-inhibit --what=idle ... sleep infinity`.

use std::collections::HashSet;
use std::sync::Mutex;
use zbus::OwnedFd;

struct InhibitState {
    holders: HashSet<String>,
    fd: Option<OwnedFd>,
}

pub struct IdleInhibitor {
    state: Mutex<InhibitState>,
}

impl Default for IdleInhibitor {
    fn default() -> Self {
        Self::new()
    }
}

impl IdleInhibitor {
    pub fn new() -> Self {
        Self {
            state: Mutex::new(InhibitState {
                holders: HashSet::new(),
                fd: None,
            }),
        }
    }

    pub fn is_active(&self) -> bool {
        let guard = self.state.lock().unwrap_or_else(|e| e.into_inner());
        !guard.holders.is_empty()
    }

    pub fn active_holders(&self) -> Vec<String> {
        let guard = self.state.lock().unwrap_or_else(|e| e.into_inner());
        let mut out: Vec<String> = guard.holders.iter().cloned().collect();
        out.sort();
        out
    }

    pub fn update_holder_set(&self, source: &str, enabled: bool) -> (bool, bool) {
        let mut guard = self.state.lock().unwrap_or_else(|e| e.into_inner());
        let clean = source.trim();
        if enabled {
            if !clean.is_empty() {
                guard.holders.insert(clean.to_string());
            }
        } else {
            guard.holders.remove(clean);
        }
        let want_fd = !guard.holders.is_empty();
        let has_fd = guard.fd.is_some();
        if !want_fd && has_fd {
            guard.fd = None;
        }
        (want_fd, has_fd)
    }

    pub async fn set_holder(
        &self,
        source: &str,
        enabled: bool,
        reason: &str,
    ) -> Result<bool, String> {
        let (want_fd, has_fd) = self.update_holder_set(source, enabled);
        if want_fd && !has_fd {
            let conn = zbus::Connection::system()
                .await
                .map_err(|e| format!("System D-Bus unavailable: {e}"))?;
            let reply = conn
                .call_method(
                    Some("org.freedesktop.login1"),
                    "/org/freedesktop/login1",
                    Some("org.freedesktop.login1.Manager"),
                    "Inhibit",
                    &("idle", "NOVA", reason, "block"),
                )
                .await
                .map_err(|e| format!("logind Inhibit failed: {e}"))?;
            let fd: OwnedFd = reply
                .body()
                .deserialize()
                .map_err(|e| format!("Failed extracting inhibit fd: {e}"))?;
            let mut guard = self.state.lock().unwrap_or_else(|e| e.into_inner());
            if !guard.holders.is_empty() {
                guard.fd = Some(fd);
            }
        }
        Ok(self.is_active())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn holder_set_tracks_multiple_sources_cleanly() {
        let inh = IdleInhibitor::new();
        assert!(!inh.is_active());
        assert_eq!(inh.update_holder_set("stay_awake", true), (true, false));
        assert!(inh.is_active());
        assert_eq!(inh.update_holder_set("live_voice", true), (true, false));
        assert_eq!(inh.active_holders(), vec!["live_voice", "stay_awake"]);
        assert_eq!(inh.update_holder_set("stay_awake", false), (true, false));
        assert!(inh.is_active());
        assert_eq!(inh.update_holder_set("live_voice", false), (false, false));
        assert!(!inh.is_active());
    }
}
