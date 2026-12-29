use super::*;
use crate::agents::AgentProviderExt;

impl AppCore {
    pub fn start_background_loops(&self) {
        // Restore persisted Stay Awake & Night Light preferences across restarts.
        let restore_core = self.clone();
        tokio::spawn(async move {
            let prefs = restore_core.system_toggles();
            if prefs.night_light_enabled
                || prefs.night_light_temp != nova_platform::wayland::gamma::DEFAULT_TEMP_K
            {
                let nl = restore_core.night_light.clone();
                let enabled = prefs.night_light_enabled;
                let temp = prefs.night_light_temp;
                let _ = tokio::task::spawn_blocking(move || {
                    nl.set_state(Some(enabled), Some(temp), false)
                })
                .await;
            }
            if prefs.stay_awake {
                let _ = restore_core
                    .idle_inhibitor
                    .set_holder("stay_awake", true, "Stay Awake")
                    .await;
            }
            let wp = restore_core.wallpaper_prefs();
            if !wp.path.is_empty() && wp.dynamic_accent.is_empty() {
                let p = std::path::PathBuf::from(&wp.path);
                if let Ok(Ok(pal)) = tokio::task::spawn_blocking(move || {
                    nova_platform::wallpaper::extract_wallpaper_palette(&p)
                })
                .await
                {
                    let mut next = restore_core.wallpaper_prefs();
                    if next.path == wp.path && next.dynamic_accent.is_empty() {
                        next.dynamic_accent = pal.accent;
                        next.swatches = pal.swatches;
                        restore_core.update_wallpaper_prefs(next);
                    }
                }
            }
        });

        // Native Wayland clipboard history watcher (`zwlr_data_control_manager_v1`)
        let clip_tx = self.events_tx.clone();
        self.clipboard.start(Some(Arc::new(move || {
            let _ = clip_tx.send(json!({ "type": "clipboard_changed" }));
        })));

        // Direct Hyprland `.socket2.sock` event listener -> broadcasts key compositor events to QML
        let hypr_tx = self.events_tx.clone();
        let (ev_tx, mut ev_rx) =
            tokio::sync::broadcast::channel::<nova_platform::hyprland_socket::HyprEvent>(64);
        tokio::spawn(async move {
            nova_platform::hyprland_socket::spawn_socket2_listener(ev_tx).await;
        });
        tokio::spawn(async move {
            while let Ok(ev) = ev_rx.recv().await {
                if matches!(
                    ev.name.as_str(),
                    "monitoradded" | "monitorremoved" | "activelayout" | "configreloaded"
                ) {
                    if matches!(
                        ev.name.as_str(),
                        "monitoradded" | "monitorremoved" | "configreloaded"
                    ) {
                        crate::server::invalidate_capabilities_cache();
                    }
                    let _ = hypr_tx.send(json!({
                        "type": "hypr_event",
                        "name": ev.name,
                        "data": ev.data,
                    }));
                }
            }
        });

        // Non-blocking warm-up of live `agy.exe models` + installed skills/agents/version
        let models_core = self.clone();
        tokio::spawn(async move {
            let mut changed = crate::agents::agy::refresh_live_models_async().await;
            if crate::agy_admin::warm_agy_cli_metadata_async().await {
                changed = true;
            }
            if changed {
                models_core.broadcast_snapshot(None);
            }
        });

        // Reap idle ACP worker processes after 15 minutes of inactivity so memory stays lean.
        let acp_reaper_core = self.clone();
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(std::time::Duration::from_secs(60));
            loop {
                interval.tick().await;
                let stale: Vec<(Arc<crate::agents::acp::AcpClient>, String)> = {
                    let mut g = crate::lock_unpoisoned(&acp_reaper_core.inner);
                    let expired_keys: Vec<String> = g
                        .acp_workers
                        .iter()
                        .filter(|(_, w)| {
                            !w.turn_active
                                && w.last_used_at.elapsed() >= Duration::from_secs(15 * 60)
                        })
                        .map(|(k, _)| k.clone())
                        .collect();
                    let mut out = Vec::new();
                    for k in expired_keys {
                        if let Some(w) = g.acp_workers.remove(&k) {
                            g.bg_pids.remove(&k);
                            out.push((w.client, w.acp_session_id));
                        }
                    }
                    out
                };
                for (client, sid) in stale {
                    client.close_session(&sid).await;
                    let _ = kill_owned_child_tree(client.pid());
                }
            }
        });

        // Safety watchdog: finalize any NOVA-managed CLI session stuck in `active` with no live worker/PID.
        let orphan_core = self.clone();
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(std::time::Duration::from_secs(5));
            loop {
                interval.tick().await;
                let now_utc = chrono::Utc::now();
                let now_str = now_utc.to_rfc3339();
                let mut fixed_any = false;
                {
                    let mut g = crate::lock_unpoisoned(&orphan_core.inner);
                    let active_acp_ids: Vec<String> = g
                        .acp_workers
                        .iter()
                        .filter(|(_, w)| w.turn_active && w.client.is_alive())
                        .map(|(k, _)| k.clone())
                        .collect();
                    let known_acp_ids: Vec<String> = g.acp_workers.keys().cloned().collect();
                    let active_warm_ids: Vec<String> = g
                        .warm_workers
                        .iter()
                        .filter(|(_, w)| w.turn_active)
                        .map(|(k, _)| k.clone())
                        .collect();
                    let known_warm_ids: Vec<String> = g.warm_workers.keys().cloned().collect();
                    let bg_pid_ids: Vec<String> = g.bg_pids.keys().cloned().collect();

                    for sess in &mut g.sessions {
                        if sess.runtime_provider.is_none() || sess.status != "active" {
                            continue;
                        }
                        let cid = &sess.conversation_id;
                        let cli_cid = sess.cli_conversation_id.as_deref();
                        let matches_any = |list: &[String]| {
                            list.iter().any(|k| k == cid || cli_cid == Some(k.as_str()))
                        };

                        let has_live_backing = if matches_any(&known_acp_ids) {
                            matches_any(&active_acp_ids)
                        } else if matches_any(&known_warm_ids) {
                            matches_any(&active_warm_ids)
                        } else {
                            matches_any(&bg_pid_ids)
                        };

                        if has_live_backing {
                            continue;
                        }

                        let stale_secs = chrono::DateTime::parse_from_rfc3339(&sess.updated_at)
                            .map(|dt| (now_utc - dt.with_timezone(&chrono::Utc)).num_seconds())
                            .unwrap_or(999);
                        let threshold_secs = if sess.bg_running { 12 } else { 600 };
                        if stale_secs >= threshold_secs {
                            sess.stop_requested = false;
                            Self::finalize_session_turn(sess, true, None, None, &now_str);
                            fixed_any = true;
                        }
                    }
                }
                if fixed_any {
                    orphan_core.persist();
                    orphan_core.broadcast_snapshot(None);
                }
            }
        });

        // Live Transcript Tail Watcher (1.1s, zero cost when file size unchanged)
        let tr_core = self.clone();
        tokio::spawn(async move {
            let mut last_sizes: HashMap<String, u64> = HashMap::new();
            let mut interval = tokio::time::interval(std::time::Duration::from_millis(1100));
            loop {
                interval.tick().await;
                let missing_tps: Vec<String> = {
                    let g = crate::lock_unpoisoned(&tr_core.inner);
                    g.sessions
                        .iter()
                        .take(6)
                        .filter(|s| {
                            s.transcript_path.is_none()
                                && !s.conversation_id.starts_with("pending-")
                                && s.runtime_provider
                                    .map(|p| p.capabilities().ide_hook_observation)
                                    .unwrap_or(true)
                        })
                        .map(|s| {
                            s.cli_conversation_id
                                .clone()
                                .unwrap_or_else(|| s.conversation_id.clone())
                        })
                        .collect()
                };
                if !missing_tps.is_empty() {
                    let discovered: Vec<(String, String)> = missing_tps
                        .into_iter()
                        .filter_map(|id| {
                            discover_transcript_path(&id, None, &Value::Null).map(|tp| (id, tp))
                        })
                        .collect();
                    if !discovered.is_empty() {
                        let mut g = crate::lock_unpoisoned(&tr_core.inner);
                        for (id, tp) in discovered {
                            if let Some(sess) = g.sessions.iter_mut().find(|s| {
                                s.conversation_id == id
                                    || s.cli_conversation_id.as_deref() == Some(id.as_str())
                            }) {
                                sess.transcript_path = Some(tp);
                            }
                        }
                    }
                }

                let targets: Vec<(String, String)> = {
                    let g = crate::lock_unpoisoned(&tr_core.inner);
                    g.sessions
                        .iter()
                        .take(6)
                        .filter_map(|s| {
                            let tp = s.transcript_path.as_ref()?.clone();
                            Some((s.conversation_id.clone(), tp))
                        })
                        .collect()
                };

                if targets.is_empty() {
                    continue;
                }

                let mut updates: Vec<(String, TranscriptInsights)> = Vec::new();
                for (cid, tp) in targets {
                    let Ok(meta) = fs::metadata(&tp) else {
                        continue;
                    };
                    let len = meta.len();
                    if last_sizes.get(&tp).copied() == Some(len) {
                        continue;
                    }
                    last_sizes.insert(tp.clone(), len);
                    if let Ok(Some(ins)) =
                        tokio::task::spawn_blocking(move || read_transcript_insights(&tp)).await
                    {
                        updates.push((cid, ins));
                    }
                }

                if updates.is_empty() {
                    continue;
                }

                let mut any_changed = false;
                {
                    let hooks_active = tr_core.cached_agy_hooks(false).nova_enabled;
                    let mut g = crate::lock_unpoisoned(&tr_core.inner);
                    for (cid, ins) in updates {
                        if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                        {
                            let is_live_run =
                                sess.status == "active" || sess.status == "waiting_approval";
                            let allow_backfill = !is_live_run || !hooks_active;
                            if apply_insights_to_session(sess, ins, allow_backfill) {
                                any_changed = true;
                            }
                        }
                    }
                }

                if any_changed {
                    tr_core.broadcast_snapshot(None);
                }
            }
        });
    }
}
