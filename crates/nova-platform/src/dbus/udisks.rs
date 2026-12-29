//! Native `org.freedesktop.UDisks2.NVMe.Controller` D-Bus SMART reader.
//! Replaces `busctl` calls in `nova-sysmon-extra.py`.

use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use zbus::{OwnedObjectPath, OwnedVariant, Variant};

const UDISKS_BUS: &str = "org.freedesktop.UDisks2";
const NVME_IFACE: &str = "org.freedesktop.UDisks2.NVMe.Controller";

fn read_small(path: &str) -> String {
    fs::read_to_string(path)
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}

fn var_u64(v: &OwnedVariant) -> Option<u64> {
    u64::try_from(v.clone())
        .ok()
        .or_else(|| u32::try_from(v.clone()).ok().map(|n| n as u64))
        .or_else(|| u16::try_from(v.clone()).ok().map(|n| n as u64))
        .or_else(|| u8::try_from(v.clone()).ok().map(|n| n as u64))
        .or_else(|| i64::try_from(v.clone()).ok().map(|n| n.max(0) as u64))
}

fn map_u64(attrs: &HashMap<String, OwnedVariant>, key: &str, default: u64) -> u64 {
    attrs.get(key).and_then(var_u64).unwrap_or(default)
}

async fn get_nvme_prop(
    conn: &zbus::Connection,
    path: &OwnedObjectPath,
    prop: &str,
) -> Option<OwnedVariant> {
    let reply = conn
        .call_method(
            Some(UDISKS_BUS),
            path.as_ref(),
            Some("org.freedesktop.DBus.Properties"),
            "Get",
            &(UDISKS_BUS_NVME_IFACE, prop),
        )
        .await
        .ok()?;
    reply.body().deserialize::<OwnedVariant>().ok()
}

const UDISKS_BUS_NVME_IFACE: &str = NVME_IFACE;

pub async fn nvme_smart() -> Value {
    let Ok(conn) = zbus::Connection::system().await else {
        return json!({ "type": "nvme-smart", "ok": false, "error": "System D-Bus unavailable" });
    };
    let Ok(reply) = conn
        .call_method(
            Some(UDISKS_BUS),
            "/org/freedesktop/UDisks2",
            Some("org.freedesktop.DBus.ObjectManager"),
            "GetManagedObjects",
            &(),
        )
        .await
    else {
        return json!({ "type": "nvme-smart", "ok": false, "error": "UDisks2 unavailable" });
    };
    type ManagedObjects = HashMap<OwnedObjectPath, HashMap<String, HashMap<String, OwnedVariant>>>;
    let Ok(objects) = reply.body().deserialize::<ManagedObjects>() else {
        return json!({ "type": "nvme-smart", "ok": false, "error": "Failed parsing UDisks2 objects" });
    };
    let Some(target) = objects
        .iter()
        .find(|(_, ifaces)| ifaces.contains_key(NVME_IFACE))
        .map(|(path, _)| path.clone())
    else {
        return json!({ "type": "nvme-smart", "ok": false, "error": "No NVMe SMART controller found" });
    };

    let empty_opts: HashMap<&str, Variant<'_>> = HashMap::new();
    let Ok(attrs_reply) = conn
        .call_method(
            Some(UDISKS_BUS),
            target.as_ref(),
            Some(NVME_IFACE),
            "SmartGetAttributes",
            &(empty_opts,),
        )
        .await
    else {
        return json!({ "type": "nvme-smart", "ok": false, "error": "SmartGetAttributes failed" });
    };
    let Ok(attrs) = attrs_reply
        .body()
        .deserialize::<HashMap<String, OwnedVariant>>()
    else {
        return json!({ "type": "nvme-smart", "ok": false, "error": "Failed parsing SMART attributes" });
    };

    let pct_used = map_u64(&attrs, "percent_used", 0);
    let avail_spare = map_u64(&attrs, "avail_spare", 100);
    let total_read_bytes = map_u64(&attrs, "total_data_read", 0);
    let total_written_bytes = map_u64(&attrs, "total_data_written", 0);
    let power_cycles = map_u64(&attrs, "power_cycles", 0);
    let unsafe_shutdowns = map_u64(&attrs, "unsafe_shutdowns", 0);
    let media_errors = map_u64(&attrs, "media_errors", 0);

    let temp_k = get_nvme_prop(&conn, &target, "SmartTemperature")
        .await
        .and_then(|v| var_u64(&v));
    let mut temp_c = temp_k
        .map(|k| (k as f64 - 273.15).round() as i64)
        .unwrap_or(0);
    if temp_c <= 0 {
        if let Some(ts) = attrs.get("temp_sensors") {
            if let Ok(list) = Vec::<u16>::try_from(ts.clone()) {
                if let Some(&first) = list.first() {
                    if first > 200 {
                        temp_c = (first as f64 - 273.15).round() as i64;
                    }
                }
            }
        }
    }

    let poh = get_nvme_prop(&conn, &target, "SmartPowerOnHours")
        .await
        .and_then(|v| var_u64(&v))
        .unwrap_or(0);
    let selftest = get_nvme_prop(&conn, &target, "SmartSelftestStatus")
        .await
        .and_then(|v| String::try_from(v).ok())
        .unwrap_or_default();
    let crit_warn = get_nvme_prop(&conn, &target, "SmartCriticalWarning")
        .await
        .and_then(|v| Vec::<String>::try_from(v).ok())
        .unwrap_or_default();

    json!({
        "type": "nvme-smart",
        "ok": true,
        "model": read_small("/sys/class/nvme/nvme0/model"),
        "firmware": read_small("/sys/class/nvme/nvme0/firmware_rev"),
        "healthPct": (100i64 - pct_used as i64).clamp(0, 100),
        "percentUsed": pct_used,
        "availSpare": avail_spare,
        "tempC": temp_c,
        "powerOnHours": poh,
        "powerCycles": power_cycles,
        "totalReadTb": ((total_read_bytes as f64 / 1e12) * 100.0).round() / 100.0,
        "totalWrittenTb": ((total_written_bytes as f64 / 1e12) * 100.0).round() / 100.0,
        "mediaErrors": media_errors,
        "unsafeShutdowns": unsafe_shutdowns,
        "selftestStatus": selftest,
        "criticalWarning": crit_warn.join(","),
    })
}
