//! Native `org.bluez` D-Bus controller with scoped `org.bluez.Agent1` pairing.
//! Replaces `bluetoothctl` and `shell/scripts/nova-bt-helper.py`.

use crate::dbus::notifications::send_notification;
use serde::Serialize;
use std::collections::HashMap;
use std::time::Duration;
use zbus::{interface, DBusError, ObjectPath, OwnedObjectPath, OwnedVariant, Variant};

const BLUEZ_BUS: &str = "org.bluez";
const AGENT_MGR_IFACE: &str = "org.bluez.AgentManager1";
const ADAPTER_IFACE: &str = "org.bluez.Adapter1";
const DEVICE_IFACE: &str = "org.bluez.Device1";
const PROPS_IFACE: &str = "org.freedesktop.DBus.Properties";

#[derive(DBusError, Debug)]
#[zbus(prefix = "org.bluez.Error")]
enum BtAgentError {
    Rejected(String),
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BtActionResult {
    pub ok: bool,
    pub message: String,
}

impl BtActionResult {
    fn ok(msg: &str) -> Self {
        Self {
            ok: true,
            message: msg.to_string(),
        }
    }
    fn err(msg: impl Into<String>) -> Self {
        Self {
            ok: false,
            message: msg.into(),
        }
    }
}

pub fn norm_mac(raw: &str) -> String {
    raw.chars()
        .filter(|c| c.is_ascii_hexdigit())
        .collect::<String>()
        .to_ascii_lowercase()
}

pub fn is_transient_connect_error(err: &str) -> bool {
    let low = err.to_ascii_lowercase();
    [
        "br-connection-page-timeout",
        "page-timeout",
        "inprogress",
        "br-connection-canceled",
        "resource temporarily unavailable",
        "software caused connection abort",
        "timeout",
    ]
    .iter()
    .any(|k| low.contains(k))
}

pub fn map_bt_error(err: &str, fallback: &str) -> String {
    let low = err.to_ascii_lowercase();
    if low.contains("authenticationcanceled")
        || low.contains("canceled")
        || low.contains("cancelled")
    {
        return "Pairing canceled".to_string();
    }
    if low.contains("authenticationfailed") || low.contains("authenticationrejected") {
        return "Pairing rejected — put device in pairing mode".to_string();
    }
    if low.contains("authenticationtimeout") {
        return "Pairing timed out — try again".to_string();
    }
    if low.contains("doesnotexist") || low.contains("unknownobject") {
        return "Device out of range — scan again".to_string();
    }
    if low.contains("inprogress") {
        return "Already in progress — wait a moment".to_string();
    }
    if low.contains("br-connection-page-timeout") || low.contains("page-timeout") {
        return "Connection timed out — make sure device is on".to_string();
    }
    if low.contains("br-connection-refused") || low.contains("connection refused") {
        return "Connection refused by device".to_string();
    }
    if low.contains("not available") || low.contains("notready") {
        return "Bluetooth adapter not ready".to_string();
    }
    if low.contains("failed") && low.contains("timeout") {
        return "Connection timed out — make sure device is on".to_string();
    }
    let clean = err.trim();
    if !clean.is_empty() && clean.len() <= 72 {
        clean.to_string()
    } else {
        fallback.to_string()
    }
}

struct NovaBtAgent {
    expected_dev_path: String,
    device_name: String,
}

impl NovaBtAgent {
    fn check_expected(&self, device: &ObjectPath<'_>) -> Result<(), BtAgentError> {
        if self.expected_dev_path.is_empty() || device.as_str() != self.expected_dev_path {
            return Err(BtAgentError::Rejected(
                "Device does not match active pairing target".to_string(),
            ));
        }
        Ok(())
    }
}

#[interface(name = "org.bluez.Agent1")]
impl NovaBtAgent {
    async fn release(&self) {}

    async fn authorize_service(
        &self,
        device: ObjectPath<'_>,
        _uuid: String,
    ) -> Result<(), BtAgentError> {
        self.check_expected(&device)
    }

    async fn request_pin_code(&self, device: ObjectPath<'_>) -> Result<String, BtAgentError> {
        self.check_expected(&device)?;
        Ok("0000".to_string())
    }

    async fn request_passkey(&self, device: ObjectPath<'_>) -> Result<u32, BtAgentError> {
        self.check_expected(&device)?;
        Ok(0)
    }

    async fn display_passkey(
        &self,
        device: ObjectPath<'_>,
        passkey: u32,
        _entered: u16,
    ) -> Result<(), BtAgentError> {
        self.check_expected(&device)?;
        let body = format!("Enter {passkey:06} on {}", self.device_name);
        let _ = send_notification(
            "NOVA Bluetooth",
            "bluetooth",
            "Pairing Passkey",
            &body,
            8000,
        )
        .await;
        Ok(())
    }

    async fn display_pin_code(
        &self,
        device: ObjectPath<'_>,
        pincode: String,
    ) -> Result<(), BtAgentError> {
        self.check_expected(&device)?;
        let body = format!("Enter PIN {pincode} on {}", self.device_name);
        let _ = send_notification("NOVA Bluetooth", "bluetooth", "Pairing PIN", &body, 8000).await;
        Ok(())
    }

    async fn request_confirmation(
        &self,
        device: ObjectPath<'_>,
        passkey: u32,
    ) -> Result<(), BtAgentError> {
        self.check_expected(&device)?;
        let body = format!("Confirming {passkey:06} with {}", self.device_name);
        let _ = send_notification(
            "NOVA Bluetooth",
            "bluetooth",
            "Bluetooth Pairing",
            &body,
            6000,
        )
        .await;
        Ok(())
    }

    async fn request_authorization(&self, device: ObjectPath<'_>) -> Result<(), BtAgentError> {
        self.check_expected(&device)
    }

    async fn cancel(&self) {}
}

async fn get_prop(
    conn: &zbus::Connection,
    path: &str,
    iface: &str,
    prop: &str,
) -> Option<OwnedVariant> {
    let reply = conn
        .call_method(
            Some(BLUEZ_BUS),
            path,
            Some(PROPS_IFACE),
            "Get",
            &(iface, prop),
        )
        .await
        .ok()?;
    reply.body().deserialize::<OwnedVariant>().ok()
}

async fn set_prop<'a>(
    conn: &zbus::Connection,
    path: &str,
    iface: &str,
    prop: &str,
    val: Variant<'a>,
) {
    let _ = conn
        .call_method(
            Some(BLUEZ_BUS),
            path,
            Some(PROPS_IFACE),
            "Set",
            &(iface, prop, val),
        )
        .await;
}

async fn find_adapter_and_device(
    conn: &zbus::Connection,
    mac: &str,
) -> Result<(Option<OwnedObjectPath>, Option<OwnedObjectPath>, String), String> {
    let reply = conn
        .call_method(
            Some(BLUEZ_BUS),
            "/",
            Some("org.freedesktop.DBus.ObjectManager"),
            "GetManagedObjects",
            &(),
        )
        .await
        .map_err(|e| map_bt_error(&e.to_string(), "Could not query BlueZ"))?;
    type ManagedObjects = HashMap<OwnedObjectPath, HashMap<String, HashMap<String, OwnedVariant>>>;
    let objects = reply
        .body()
        .deserialize::<ManagedObjects>()
        .map_err(|e| format!("Failed parsing BlueZ objects: {e}"))?;

    let want = norm_mac(mac);
    let mut adapter_path: Option<OwnedObjectPath> = None;
    let mut device_path: Option<OwnedObjectPath> = None;
    let mut device_name = "Bluetooth device".to_string();

    for (path, ifaces) in objects {
        if adapter_path.is_none() && ifaces.contains_key(ADAPTER_IFACE) {
            adapter_path = Some(path.clone());
        }
        if !want.is_empty() {
            if let Some(dev_props) = ifaces.get(DEVICE_IFACE) {
                let addr = dev_props
                    .get("Address")
                    .and_then(|v| String::try_from(v.clone()).ok())
                    .unwrap_or_default();
                if norm_mac(&addr) == want {
                    device_path = Some(path.clone());
                    for k in ["Alias", "Name", "Address"] {
                        if let Some(s) = dev_props
                            .get(k)
                            .and_then(|v| String::try_from(v.clone()).ok())
                            .filter(|s| !s.is_empty())
                        {
                            device_name = s;
                            break;
                        }
                    }
                    if let Some(ad) = dev_props
                        .get("Adapter")
                        .and_then(|v| OwnedObjectPath::try_from(v.clone()).ok())
                    {
                        adapter_path = Some(ad);
                    }
                }
            }
        }
    }
    Ok((adapter_path, device_path, device_name))
}

async fn ensure_adapter_ready(conn: &zbus::Connection, adapter_path: &str, pairable: bool) {
    let powered = get_prop(conn, adapter_path, ADAPTER_IFACE, "Powered")
        .await
        .and_then(|v| bool::try_from(v).ok())
        .unwrap_or(false);
    if !powered {
        set_prop(
            conn,
            adapter_path,
            ADAPTER_IFACE,
            "Powered",
            Variant::from(true),
        )
        .await;
        tokio::time::sleep(Duration::from_millis(350)).await;
    }
    if pairable {
        set_prop(
            conn,
            adapter_path,
            ADAPTER_IFACE,
            "PairableTimeout",
            Variant::from(60u32),
        )
        .await;
        set_prop(
            conn,
            adapter_path,
            ADAPTER_IFACE,
            "Pairable",
            Variant::from(true),
        )
        .await;
    }
}

async fn stop_discovery_if_running(conn: &zbus::Connection, adapter_path: &str) {
    let discovering = get_prop(conn, adapter_path, ADAPTER_IFACE, "Discovering")
        .await
        .and_then(|v| bool::try_from(v).ok())
        .unwrap_or(false);
    if discovering {
        let _ = conn
            .call_method(
                Some(BLUEZ_BUS),
                adapter_path,
                Some(ADAPTER_IFACE),
                "StopDiscovery",
                &(),
            )
            .await;
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
}

async fn connect_with_retry(conn: &zbus::Connection, dev_path: &str) -> BtActionResult {
    for attempt in 0..2 {
        let call = conn.call_method(
            Some(BLUEZ_BUS),
            dev_path,
            Some(DEVICE_IFACE),
            "Connect",
            &(),
        );
        match tokio::time::timeout(Duration::from_secs(18), call).await {
            Ok(Ok(_)) => return BtActionResult::ok("Connected"),
            Ok(Err(e)) => {
                let s = e.to_string();
                if attempt == 0 && is_transient_connect_error(&s) {
                    tokio::time::sleep(Duration::from_millis(900)).await;
                    continue;
                }
                return BtActionResult::err(map_bt_error(&s, "Connection failed"));
            }
            Err(_) => {
                if attempt == 0 {
                    tokio::time::sleep(Duration::from_millis(900)).await;
                    continue;
                }
                return BtActionResult::err("Connection timed out — make sure device is on");
            }
        }
    }
    BtActionResult::err("Connection failed")
}

pub async fn bt_action(action: &str, mac: &str) -> BtActionResult {
    let act = action.trim().to_ascii_lowercase();
    if !matches!(act.as_str(), "pair" | "connect" | "disconnect" | "forget") {
        return BtActionResult::err(format!("Unknown Bluetooth action: '{act}'"));
    }
    let clean_mac = mac.trim();
    if norm_mac(clean_mac).len() != 12 {
        return BtActionResult::err("Invalid Bluetooth address");
    }

    let conn = match zbus::Connection::system().await {
        Ok(c) => c,
        Err(e) => return BtActionResult::err(format!("System D-Bus unavailable: {e}")),
    };
    let (adapter_opt, dev_opt, device_name) = match find_adapter_and_device(&conn, clean_mac).await
    {
        Ok(v) => v,
        Err(e) => return BtActionResult::err(e),
    };
    let Some(adapter_path) = adapter_opt else {
        return BtActionResult::err("No Bluetooth adapter found");
    };
    let Some(dev_path) = dev_opt else {
        return BtActionResult::err("Device out of range — scan again");
    };

    if act == "disconnect" {
        return match conn
            .call_method(
                Some(BLUEZ_BUS),
                dev_path.as_ref(),
                Some(DEVICE_IFACE),
                "Disconnect",
                &(),
            )
            .await
        {
            Ok(_) => BtActionResult::ok("Disconnected"),
            Err(e) => BtActionResult::err(map_bt_error(&e.to_string(), "Disconnect failed")),
        };
    }

    if act == "forget" {
        let connected = get_prop(&conn, dev_path.as_str(), DEVICE_IFACE, "Connected")
            .await
            .and_then(|v| bool::try_from(v).ok())
            .unwrap_or(false);
        if connected {
            let _ = conn
                .call_method(
                    Some(BLUEZ_BUS),
                    dev_path.as_ref(),
                    Some(DEVICE_IFACE),
                    "Disconnect",
                    &(),
                )
                .await;
        }
        return match conn
            .call_method(
                Some(BLUEZ_BUS),
                adapter_path.as_ref(),
                Some(ADAPTER_IFACE),
                "RemoveDevice",
                &(dev_path.as_ref(),),
            )
            .await
        {
            Ok(_) => BtActionResult::ok("Removed"),
            Err(e) => BtActionResult::err(map_bt_error(&e.to_string(), "Remove failed")),
        };
    }

    // pair or connect with scoped temporary Agent1
    let agent_path_str = format!("/org/nova/bt_agent_{}", uuid::Uuid::new_v4().simple());
    let agent_obj_path = match ObjectPath::try_from(agent_path_str.as_str()) {
        Ok(p) => p,
        Err(e) => return BtActionResult::err(e.to_string()),
    };
    let agent = NovaBtAgent {
        expected_dev_path: dev_path.to_string(),
        device_name,
    };
    if let Err(e) = conn.object_server().at(&agent_obj_path, agent).await {
        return BtActionResult::err(format!("Failed mounting BlueZ Agent1: {e}"));
    }
    let reg_res = conn
        .call_method(
            Some(BLUEZ_BUS),
            "/org/bluez",
            Some(AGENT_MGR_IFACE),
            "RegisterAgent",
            &(&agent_obj_path, "DisplayYesNo"),
        )
        .await;
    if reg_res.is_ok() {
        let _ = conn
            .call_method(
                Some(BLUEZ_BUS),
                "/org/bluez",
                Some(AGENT_MGR_IFACE),
                "RequestDefaultAgent",
                &(&agent_obj_path,),
            )
            .await;
    }

    ensure_adapter_ready(&conn, adapter_path.as_str(), act == "pair").await;
    stop_discovery_if_running(&conn, adapter_path.as_str()).await;

    let mut result = BtActionResult::err("Bluetooth operation failed");
    let mut proceed_connect = true;

    if act == "pair" {
        let already_paired = get_prop(&conn, dev_path.as_str(), DEVICE_IFACE, "Paired")
            .await
            .and_then(|v| bool::try_from(v).ok())
            .unwrap_or(false);
        if !already_paired {
            let pair_call = conn.call_method(
                Some(BLUEZ_BUS),
                dev_path.as_ref(),
                Some(DEVICE_IFACE),
                "Pair",
                &(),
            );
            match tokio::time::timeout(Duration::from_secs(28), pair_call).await {
                Ok(Ok(_)) => {}
                Ok(Err(e)) => {
                    let s = e.to_string();
                    let low = s.to_ascii_lowercase();
                    if !low.contains("alreadyexists") && !low.contains("already paired") {
                        result = BtActionResult::err(map_bt_error(&s, "Pairing failed"));
                        proceed_connect = false;
                    }
                }
                Err(_) => {
                    let _ = conn
                        .call_method(
                            Some(BLUEZ_BUS),
                            dev_path.as_ref(),
                            Some(DEVICE_IFACE),
                            "CancelPairing",
                            &(),
                        )
                        .await;
                    result = BtActionResult::err("Pairing timed out — put device in pairing mode");
                    proceed_connect = false;
                }
            }
        }
    }

    if proceed_connect {
        set_prop(
            &conn,
            dev_path.as_str(),
            DEVICE_IFACE,
            "Trusted",
            Variant::from(true),
        )
        .await;
        tokio::time::sleep(Duration::from_millis(450)).await;
        result = connect_with_retry(&conn, dev_path.as_str()).await;
    }

    // Guaranteed cleanup on every exit path
    set_prop(
        &conn,
        adapter_path.as_str(),
        ADAPTER_IFACE,
        "Pairable",
        Variant::from(false),
    )
    .await;
    if reg_res.is_ok() {
        let _ = conn
            .call_method(
                Some(BLUEZ_BUS),
                "/org/bluez",
                Some(AGENT_MGR_IFACE),
                "UnregisterAgent",
                &(&agent_obj_path,),
            )
            .await;
    }
    let _ = conn
        .object_server()
        .remove::<NovaBtAgent, _>(&agent_obj_path)
        .await;

    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_mac_and_maps_errors() {
        assert_eq!(norm_mac("AA:BB:CC:11:22:33"), "aabbcc112233");
        assert_eq!(norm_mac("aa-bb-cc-11-22-33"), "aabbcc112233");
        assert!(is_transient_connect_error(
            "org.bluez.Error.Failed: br-connection-page-timeout"
        ));
        assert!(!is_transient_connect_error("br-connection-refused"));
        assert_eq!(
            map_bt_error("AuthenticationCanceled", "fallback"),
            "Pairing canceled"
        );
        assert_eq!(
            map_bt_error("br-connection-refused", "fallback"),
            "Connection refused by device"
        );
    }
}
