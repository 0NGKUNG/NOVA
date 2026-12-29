//! Native `org.freedesktop.Notifications.Notify` D-Bus client.
//! Replaces `notify-send` subprocess calls across `nova-platform`, `nova-daemon`, and Quickshell.

use std::collections::HashMap;
use zbus::Variant;

pub async fn send_notification(
    app_name: &str,
    icon: &str,
    summary: &str,
    body: &str,
    timeout_ms: i32,
) -> Result<u32, String> {
    let conn = zbus::Connection::session()
        .await
        .map_err(|e| format!("Session D-Bus unavailable: {e}"))?;
    let actions: Vec<&str> = Vec::new();
    let hints: HashMap<&str, Variant<'_>> = HashMap::new();
    let reply = conn
        .call_method(
            Some("org.freedesktop.Notifications"),
            "/org/freedesktop/Notifications",
            Some("org.freedesktop.Notifications"),
            "Notify",
            &(
                app_name, 0u32, icon, summary, body, actions, hints, timeout_ms,
            ),
        )
        .await
        .map_err(|e| format!("Notifications.Notify failed: {e}"))?;
    reply
        .body()
        .deserialize::<u32>()
        .map_err(|e| format!("Failed parsing notification id: {e}"))
}
