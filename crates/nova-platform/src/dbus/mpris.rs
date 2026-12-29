//! Native `org.mpris.MediaPlayer2` D-Bus client.
//! Replaces `busctl --user` and `playerctl` subprocess calls.

use serde_json::{json, Value};
use std::collections::HashMap;
use zbus::{ObjectPath, OwnedObjectPath, OwnedVariant};

pub fn short_player_name(bus: &str) -> String {
    let trimmed = bus.strip_prefix("org.mpris.MediaPlayer2.").unwrap_or(bus);
    trimmed.split('.').next().unwrap_or(trimmed).to_string()
}

pub fn format_secs(secs: i64) -> String {
    let s = secs.max(0);
    let mins = s / 60;
    let rem = s % 60;
    format!("{mins}:{rem:02}")
}

pub async fn list_player_buses(conn: &zbus::Connection) -> Vec<String> {
    let Ok(reply) = conn
        .call_method(
            Some("org.freedesktop.DBus"),
            "/org/freedesktop/DBus",
            Some("org.freedesktop.DBus"),
            "ListNames",
            &(),
        )
        .await
    else {
        return Vec::new();
    };
    let Ok(names) = reply.body().deserialize::<Vec<String>>() else {
        return Vec::new();
    };
    names
        .into_iter()
        .filter(|n| n.starts_with("org.mpris.MediaPlayer2."))
        .collect()
}

async fn get_player_prop(conn: &zbus::Connection, bus: &str, prop: &str) -> Option<OwnedVariant> {
    let reply = conn
        .call_method(
            Some(bus),
            "/org/mpris/MediaPlayer2",
            Some("org.freedesktop.DBus.Properties"),
            "Get",
            &("org.mpris.MediaPlayer2.Player", prop),
        )
        .await
        .ok()?;
    reply.body().deserialize::<OwnedVariant>().ok()
}

fn variant_to_i64(v: &OwnedVariant) -> Option<i64> {
    v.clone()
        .try_into()
        .ok()
        .or_else(|| u64::try_from(v.clone()).ok().map(|u| u as i64))
        .or_else(|| i32::try_from(v.clone()).ok().map(|i| i as i64))
}

fn variant_to_string(v: &OwnedVariant) -> Option<String> {
    String::try_from(v.clone()).ok().or_else(|| {
        OwnedObjectPath::try_from(v.clone())
            .ok()
            .map(|p| p.to_string())
    })
}

fn extract_metadata(
    meta_var: Option<OwnedVariant>,
) -> (String, String, Option<i64>, Option<String>) {
    let Some(mv) = meta_var else {
        return (String::new(), String::new(), None, None);
    };
    let Ok(map) = HashMap::<String, OwnedVariant>::try_from(mv) else {
        return (String::new(), String::new(), None, None);
    };
    let title = map
        .get("xesam:title")
        .and_then(variant_to_string)
        .unwrap_or_default();
    let artist = map
        .get("xesam:artist")
        .and_then(|v| {
            Vec::<String>::try_from(v.clone())
                .ok()
                .map(|arr| arr.join(", "))
                .or_else(|| variant_to_string(v))
        })
        .unwrap_or_default();
    let len_us = map.get("mpris:length").and_then(variant_to_i64);
    let track_id = map.get("mpris:trackid").and_then(variant_to_string);
    (title, artist, len_us, track_id)
}

async fn select_bus(conn: &zbus::Connection, requested: Option<&str>) -> Result<String, String> {
    let buses = list_player_buses(conn).await;
    if buses.is_empty() {
        return Err("No active MPRIS2 media player found.".to_string());
    }
    if let Some(req) = requested.map(str::trim).filter(|s| !s.is_empty()) {
        let low = req.to_ascii_lowercase();
        if let Some(found) = buses.iter().find(|b| b.to_ascii_lowercase().contains(&low)) {
            return Ok(found.clone());
        }
        return Err(format!("No MPRIS2 media player matching '{req}'."));
    }
    for bus in &buses {
        if let Some(st_var) = get_player_prop(conn, bus, "PlaybackStatus").await {
            if variant_to_string(&st_var).is_some_and(|s| s.eq_ignore_ascii_case("playing")) {
                return Ok(bus.clone());
            }
        }
    }
    Ok(buses[0].clone())
}

pub async fn media_info() -> Result<Value, String> {
    let conn = zbus::Connection::session()
        .await
        .map_err(|e| format!("Session D-Bus unavailable: {e}"))?;
    let buses = list_player_buses(&conn).await;
    let mut players = Vec::new();
    let mut active_idx: Option<usize> = None;

    for bus in &buses {
        let status = get_player_prop(&conn, bus, "PlaybackStatus")
            .await
            .and_then(|v| variant_to_string(&v))
            .unwrap_or_else(|| "Stopped".to_string());
        let meta_var = get_player_prop(&conn, bus, "Metadata").await;
        let (title, artist, len_us, track_id) = extract_metadata(meta_var);
        let pos_us = get_player_prop(&conn, bus, "Position")
            .await
            .and_then(|v| variant_to_i64(&v));
        let pos_secs = pos_us.map(|u| u / 1_000_000);
        let len_secs = len_us.map(|u| u / 1_000_000);

        let idx = players.len();
        if status.eq_ignore_ascii_case("playing") || active_idx.is_none() {
            active_idx = Some(idx);
        }
        players.push(json!({
            "player": short_player_name(bus),
            "bus": bus,
            "status": status,
            "artist": artist,
            "title": title,
            "trackId": track_id,
            "positionSecs": pos_secs,
            "lengthSecs": len_secs,
            "positionText": pos_secs.map(format_secs),
            "lengthText": len_secs.map(format_secs),
            "positionUs": pos_us,
        }));
    }

    let active_player = active_idx
        .map(|i| players[i].clone())
        .unwrap_or(Value::Null);
    Ok(json!({
        "ok": true,
        "count": players.len(),
        "activePlayer": active_player,
        "players": players,
        "backend": "mpris",
    }))
}

pub async fn media_action(
    command: &str,
    player: Option<&str>,
    count: i64,
) -> Result<Value, String> {
    let (short_cmd, method) = match command.trim().to_ascii_lowercase().as_str() {
        "play_pause" | "toggle" => ("play-pause", "PlayPause"),
        "play" => ("play", "Play"),
        "pause" => ("pause", "Pause"),
        "next" => ("next", "Next"),
        "previous" | "prev" => ("previous", "Previous"),
        other => {
            return Err(format!(
                "Unknown media command '{other}'. Use play_pause, play, pause, next, or previous."
            ));
        }
    };
    let repeat_count = if matches!(short_cmd, "next" | "previous") {
        count.clamp(1, 10)
    } else {
        1
    };
    let conn = zbus::Connection::session()
        .await
        .map_err(|e| format!("Session D-Bus unavailable: {e}"))?;
    let bus = select_bus(&conn, player).await?;
    for i in 0..repeat_count {
        conn.call_method(
            Some(bus.as_str()),
            "/org/mpris/MediaPlayer2",
            Some("org.mpris.MediaPlayer2.Player"),
            method,
            &(),
        )
        .await
        .map_err(|e| format!("MPRIS {method} failed: {e}"))?;
        if i + 1 < repeat_count {
            tokio::time::sleep(std::time::Duration::from_millis(220)).await;
        }
    }
    Ok(json!({
        "ok": true,
        "command": short_cmd,
        "count": repeat_count,
        "player": short_player_name(&bus),
        "backend": "mpris",
    }))
}

pub async fn media_seek(
    delta_seconds: Option<i64>,
    position_seconds: Option<i64>,
    player: Option<&str>,
) -> Result<Value, String> {
    let conn = zbus::Connection::session()
        .await
        .map_err(|e| format!("Session D-Bus unavailable: {e}"))?;
    let bus = select_bus(&conn, player).await?;
    if let Some(pos) = position_seconds {
        if !(0..=86_400).contains(&pos) {
            return Err("position_seconds must be between 0 and 86400.".to_string());
        }
        let meta_var = get_player_prop(&conn, &bus, "Metadata").await;
        let (_, _, _, track_id) = extract_metadata(meta_var);
        let track_path = track_id
            .as_deref()
            .and_then(|t| ObjectPath::try_from(t).ok())
            .unwrap_or_else(|| {
                ObjectPath::from_static_str_unchecked("/org/mpris/MediaPlayer2/TrackList/NoTrack")
            });
        conn.call_method(
            Some(bus.as_str()),
            "/org/mpris/MediaPlayer2",
            Some("org.mpris.MediaPlayer2.Player"),
            "SetPosition",
            &(track_path, pos.saturating_mul(1_000_000)),
        )
        .await
        .map_err(|e| format!("MPRIS SetPosition failed: {e}"))?;
    } else if let Some(delta) = delta_seconds {
        if !(-3600..=3600).contains(&delta) || delta == 0 {
            return Err("delta_seconds must be non-zero between -3600 and 3600.".to_string());
        }
        conn.call_method(
            Some(bus.as_str()),
            "/org/mpris/MediaPlayer2",
            Some("org.mpris.MediaPlayer2.Player"),
            "Seek",
            &(delta.saturating_mul(1_000_000)),
        )
        .await
        .map_err(|e| format!("MPRIS Seek failed: {e}"))?;
    } else {
        return Err("Provide delta_seconds or position_seconds.".to_string());
    }
    Ok(json!({
        "ok": true,
        "player": short_player_name(&bus),
        "backend": "mpris",
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_player_names_and_timestamps() {
        assert_eq!(
            short_player_name("org.mpris.MediaPlayer2.chromium.instance267531"),
            "chromium"
        );
        assert_eq!(
            short_player_name("org.mpris.MediaPlayer2.spotify"),
            "spotify"
        );
        assert_eq!(format_secs(0), "0:00");
        assert_eq!(format_secs(65), "1:05");
        assert_eq!(format_secs(238), "3:58");
    }
}
