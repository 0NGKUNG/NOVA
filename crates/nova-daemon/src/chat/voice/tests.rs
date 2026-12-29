use super::*;
use serde_json::json;

#[test]
fn parses_jarvis_commands_including_natural_and_thai_phrases() {
    assert_eq!(
        parse_jarvis_command("record"),
        JarvisCommand::StartRecord {
            mode_id: "note-record".to_string(),
            title: None,
            dispatch_command: false,
        }
    );
    assert_eq!(
        parse_jarvis_command("/record lecture OS Scheduling!"),
        JarvisCommand::StartRecord {
            mode_id: "note-record".to_string(),
            title: Some("OS Scheduling".to_string()),
            dispatch_command: false,
        }
    );
    assert_eq!(
        parse_jarvis_command("start recording meeting Sprint 4."),
        JarvisCommand::StartRecord {
            mode_id: "meeting-note".to_string(),
            title: Some("Sprint 4".to_string()),
            dispatch_command: false,
        }
    );
    assert_eq!(
        parse_jarvis_command("draft SE presentation intro"),
        JarvisCommand::StartRecord {
            mode_id: "idea-summary".to_string(),
            title: Some("SE presentation intro".to_string()),
            dispatch_command: false,
        }
    );
    assert_eq!(
        parse_jarvis_command("ptt"),
        JarvisCommand::StartRecord {
            mode_id: "ptt".to_string(),
            title: None,
            dispatch_command: true,
        }
    );
    assert_eq!(parse_jarvis_command("Stop."), JarvisCommand::Stop);
    assert_eq!(parse_jarvis_command("หยุด"), JarvisCommand::Stop);
    assert_eq!(parse_jarvis_command("cancel"), JarvisCommand::Cancel);
    assert_eq!(
        parse_jarvis_command("read"),
        JarvisCommand::Speak { text: None }
    );
    assert_eq!(
        parse_jarvis_command("speak Hello NOVA"),
        JarvisCommand::Speak {
            text: Some("Hello NOVA".to_string())
        }
    );
    assert_eq!(
        parse_jarvis_command("start talk session Distributed Systems"),
        JarvisCommand::StartLive {
            mode_id: "quiz".to_string(),
            topic: Some("Distributed Systems".to_string()),
            target_language_code: None,
        }
    );
    assert_eq!(
        parse_jarvis_command("translate to Thai"),
        JarvisCommand::StartLive {
            mode_id: "translate".to_string(),
            topic: None,
            target_language_code: Some("th".to_string()),
        }
    );
    assert_eq!(
        parse_jarvis_command("autospeak on"),
        JarvisCommand::SetAutoSpeak { enabled: true }
    );
    assert_eq!(
        parse_jarvis_command("toggle meeting"),
        JarvisCommand::Toggle {
            mode_id: Some("meeting-note".to_string())
        }
    );
    assert_eq!(
        parse_jarvis_command("explain quicksort complexity"),
        JarvisCommand::Chat {
            prompt: "explain quicksort complexity".to_string()
        }
    );

    // Natural EN & TH phrasing for start / stop / cancel
    assert_eq!(
        parse_jarvis_command("hey can you record my meeting please?"),
        JarvisCommand::StartRecord {
            mode_id: "meeting-note".to_string(),
            title: None,
            dispatch_command: false,
        }
    );
    assert_eq!(
        parse_jarvis_command("เริ่มอัดเสียงประชุมหน่อยค่ะ"),
        JarvisCommand::StartRecord {
            mode_id: "meeting-note".to_string(),
            title: None,
            dispatch_command: false,
        }
    );
    assert_eq!(
        parse_jarvis_command("อัดเลคเชอร์หน่อย"),
        JarvisCommand::StartRecord {
            mode_id: "note-record".to_string(),
            title: None,
            dispatch_command: false,
        }
    );
    assert_eq!(
        parse_jarvis_command("อยากเก็บไอเดียพรีเซนต์"),
        JarvisCommand::StartRecord {
            mode_id: "idea-summary".to_string(),
            title: Some("พรีเซนต์".to_string()),
            dispatch_command: false,
        }
    );
    assert_eq!(
        parse_jarvis_command("quiz me on Operating Systems please"),
        JarvisCommand::StartLive {
            mode_id: "quiz".to_string(),
            topic: Some("Operating Systems".to_string()),
            target_language_code: None,
        }
    );
    assert_eq!(
        parse_jarvis_command("ซ้อมสอบเรื่อง Graphs หน่อย"),
        JarvisCommand::StartLive {
            mode_id: "quiz".to_string(),
            topic: Some("Graphs".to_string()),
            target_language_code: None,
        }
    );
    assert_eq!(
        parse_jarvis_command("คุยสดกันหน่อย"),
        JarvisCommand::StartLive {
            mode_id: "live".to_string(),
            topic: None,
            target_language_code: None,
        }
    );
    assert_eq!(
        parse_jarvis_command("แปลเป็นภาษาอังกฤษหน่อย"),
        JarvisCommand::StartLive {
            mode_id: "translate".to_string(),
            topic: None,
            target_language_code: Some("en".to_string()),
        }
    );
    assert_eq!(
        parse_jarvis_command("that's all, thanks"),
        JarvisCommand::Stop
    );
    assert_eq!(parse_jarvis_command("hang up please"), JarvisCommand::Stop);
    assert_eq!(parse_jarvis_command("พอแล้วค่ะ"), JarvisCommand::Stop);
    assert_eq!(parse_jarvis_command("ปิดสายได้เลย"), JarvisCommand::Stop);
    assert_eq!(
        parse_jarvis_command("ยกเลิกอัดเสียงหน่อย"),
        JarvisCommand::Cancel
    );
    assert_eq!(parse_jarvis_command("never mind"), JarvisCommand::Cancel);

    // Non-command questions must still go to Chat
    assert_eq!(
        parse_jarvis_command("how do I record my screen in Hyprland"),
        JarvisCommand::Chat {
            prompt: "how do I record my screen in Hyprland".to_string()
        }
    );
    assert_eq!(
        parse_jarvis_command("what is a quiz"),
        JarvisCommand::Chat {
            prompt: "what is a quiz".to_string()
        }
    );
}

#[test]
fn builds_transcribe_tts_and_live_payloads_matching_v1beta_schemas() {
    let smart = build_transcribe_body(
        json!({"type": "audio", "uri": "https://example/file", "mime_type": "audio/mp3"}),
        "smart",
        false,
        &["th-TH".to_string(), "en-US".to_string()],
        &["Hyprland".to_string(), "NOVA".to_string()],
        None,
        true,
    );
    assert_eq!(smart["model"], DEFAULT_TRANSCRIBE_MODEL);
    assert_eq!(smart["background"], true);
    assert_eq!(
        smart["generation_config"]["transcription_config"]["mode"],
        "smart"
    );
    assert_eq!(
        smart["generation_config"]["transcription_config"]["custom_vocabulary"],
        json!(["Hyprland", "NOVA"])
    );

    let diarize = build_transcribe_body(
        json!({"type": "audio", "data": "AAA=", "mime_type": "audio/wav"}),
        "smart", // diarization must override to verbatim
        true,
        &[],
        &[],
        None,
        false,
    );
    assert_eq!(
        diarize["generation_config"]["transcription_config"]["mode"],
        json!({"type": "verbatim", "diarization_mode": "speaker"})
    );
    assert!(diarize.get("background").is_none());

    let tts = build_tts_body(DEFAULT_TTS_MODEL, "สวัสดีครับ", "Kore", Some("calm"));
    assert_eq!(tts["model"], DEFAULT_TTS_MODEL);
    assert_eq!(tts["response_format"]["type"], "audio");
    assert_eq!(
        tts["generation_config"]["speech_config"][0]["voice"],
        "Kore"
    );
    assert_eq!(
        tts["input"][0]["content"][0]["annotations"][0]["type"],
        "speech_metadata"
    );

    let quiz_mode = find_voice_mode("quiz").expect("quiz built-in exists");
    let quiz_tok = build_ephemeral_token_body(&quiz_mode, Some("Graphs"), None, None, 20).unwrap();
    assert_eq!(quiz_tok["uses"], 1);
    assert_eq!(
        quiz_tok["bidiGenerateContentSetup"]["model"],
        "models/gemini-live-1"
    );
    assert_eq!(
        quiz_tok["bidiGenerateContentSetup"]["generationConfig"]["responseModalities"],
        json!(["AUDIO"])
    );
    let lang_codes = quiz_tok["bidiGenerateContentSetup"]["inputAudioTranscription"]
        ["languageCodes"]
        .as_array()
        .expect("languageCodes array");
    assert!(!lang_codes.is_empty());
    assert!(lang_codes
        .iter()
        .all(|v| v.as_str().is_some_and(|s| !s.is_empty())));

    let trans_mode = find_voice_mode("translate").expect("translate built-in exists");
    let trans_setup = build_live_setup_object(&trans_mode, None, Some("th"), Some("Kore")).unwrap();
    assert_eq!(trans_setup["model"], "models/gemini-4-live-translate");
    // speechConfig must be a sibling of translationConfig inside generationConfig
    assert_eq!(
        trans_setup["generationConfig"]["translationConfig"]["targetLanguageCode"],
        "th"
    );
    assert!(trans_setup["generationConfig"]["translationConfig"]
        .get("speechConfig")
        .is_none());
    assert_eq!(
        trans_setup["generationConfig"]["speechConfig"]["voiceConfig"]["prebuiltVoiceConfig"]
            ["voiceName"],
        "Kore"
    );
}

#[test]
fn extracts_text_audio_and_live_server_messages() {
    let text_resp = json!({
        "steps": [
            { "type": "thought", "content": [{ "type": "text", "text": "hidden" }] },
            { "type": "model_output", "content": [{ "type": "text", "text": "Line 1" }] },
            { "type": "model_output", "content": [{ "type": "text", "text": "Line 2" }] }
        ]
    });
    assert_eq!(
        extract_interaction_output_text(&text_resp),
        "Line 1\nLine 2"
    );

    let audio_resp = json!({
        "steps": [
            {
                "type": "model_output",
                "content": [{ "type": "audio", "mime_type": "audio/wav", "data": "UklGRg==" }]
            }
        ]
    });
    assert_eq!(
        extract_interaction_output_audio(&audio_resp),
        Some(("audio/wav".to_string(), "UklGRg==".to_string()))
    );

    let live_raw = json!({
        "setupComplete": {},
        "goAway": { "timeLeft": "45s" },
        "usageMetadata": { "promptTokenCount": 1200, "cachedContentTokenCount": 800, "responseTokenCount": 300, "totalTokenCount": 1500 },
        "serverContent": {
            "interrupted": true,
            "turnComplete": true,
            "inputTranscription": { "text": "Hi " },
            "outputTranscription": { "text": "Hello!" },
            "modelTurn": {
                "parts": [{ "inlineData": { "data": "AQID" } }]
            }
        }
    })
    .to_string();
    let evs = parse_live_server_message(&live_raw);
    assert!(evs.contains(&ParsedLiveEvent::SetupComplete));
    assert!(evs.contains(&ParsedLiveEvent::GoAway(Some("45s".to_string()))));
    assert!(evs.contains(&ParsedLiveEvent::Interrupted));
    assert!(evs.contains(&ParsedLiveEvent::AudioChunk(vec![1, 2, 3])));
    assert!(evs.contains(&ParsedLiveEvent::InputTranscript("Hi ".to_string())));
    assert!(evs.contains(&ParsedLiveEvent::OutputTranscript("Hello!".to_string())));
    assert!(evs.contains(&ParsedLiveEvent::TurnComplete));
    assert!(evs
        .iter()
        .any(|e| matches!(e, ParsedLiveEvent::Usage(u) if u["totalTokenCount"] == 1500)));
}

#[test]
fn parses_wav_duration_including_extra_chunks_and_validates_ids() {
    // 16 kHz, mono, 16-bit PCM => byte_rate = 32000 bytes/sec, 2 sec data = 64000 bytes
    let mut wav = Vec::new();
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&0u32.to_le_bytes());
    wav.extend_from_slice(b"WAVE");
    wav.extend_from_slice(b"JUNK");
    wav.extend_from_slice(&3u32.to_le_bytes()); // odd chunk len to test padding
    wav.extend_from_slice(&[0u8; 4]);
    wav.extend_from_slice(b"fmt ");
    wav.extend_from_slice(&16u32.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes()); // PCM
    wav.extend_from_slice(&1u16.to_le_bytes()); // mono
    wav.extend_from_slice(&16000u32.to_le_bytes()); // sample rate
    wav.extend_from_slice(&32000u32.to_le_bytes()); // byte rate
    wav.extend_from_slice(&2u16.to_le_bytes()); // block align
    wav.extend_from_slice(&16u16.to_le_bytes()); // bits
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&64000u32.to_le_bytes());
    wav.extend(std::iter::repeat_n(0u8, 64000));

    let dur = parse_wav_duration_bytes(&wav).expect("valid wav duration");
    assert!((dur - 2.0).abs() < 0.001);

    assert_eq!(sanitize_mode_id(" Standup Note! ").unwrap(), "standup-note");
    assert!(sanitize_mode_id("   ").is_err());
    assert_eq!(validate_language_code("th-TH").unwrap(), "th-TH");
    assert!(validate_language_code("th;rm").is_err());
    assert!(find_voice_mode("meeting").is_some());
    assert!(find_voice_mode("lecture").is_some());
    assert!(find_voice_mode("draft").is_some());
    assert!(parse_wpctl_is_muted("Volume: 1.00 [MUTED]\n"));
    assert!(!parse_wpctl_is_muted("Volume: 0.85\n"));
    assert_eq!(compute_pcm16_level(&[]), 0.0);
    assert_eq!(compute_pcm16_level(&[0, 0, 0, 0]), 0.0);
    let loud = 12000i16.to_le_bytes();
    let lvl = compute_pcm16_level(&[loud[0], loud[1], loud[0], loud[1]]);
    assert!(lvl > 0.5 && lvl <= 1.0);
    let hiss = 250i16.to_le_bytes(); // quiet room hiss below noise floor
    assert_eq!(
        compute_pcm16_level(&[hiss[0], hiss[1], hiss[0], hiss[1]]),
        0.0
    );
    assert_eq!(
        pick_clean_mic_from_pactl("61\talsa_input.mic\tPipeWire\n70\tnova_voice_clean\tPipeWire\n"),
        Some("nova_voice_clean".to_string())
    );
    assert_eq!(
        pick_clean_mic_from_pactl("70\tnova_voice_clean\tPipeWire\n71\trnnoise_source\tPipeWire\n"),
        Some("rnnoise_source".to_string())
    );
    assert_eq!(
        pick_echo_cancel_sink_from_pactl(
            "42\tnova_voice_echo_ref\tPipeWire\n72\talsa_output.speaker\tPipeWire\n"
        ),
        Some("nova_voice_echo_ref".to_string())
    );
    assert_eq!(
        pick_echo_cancel_sink_from_pactl("72\talsa_output.speaker\tPipeWire\n"),
        None
    );
    // Silence returns all-zero spectrum bands (bars stay flat on idle).
    assert_eq!(
        compute_pcm16_bands(&[0u8; 1024], 16000.0),
        [0u16; LIVE_BAND_COUNT]
    );
    assert_eq!(compute_pcm16_rms(&[0u8; 1024]), 0.0);
    let loud_pcm: Vec<u8> = (0..160).flat_map(|_| (12000i16).to_le_bytes()).collect();
    assert!(compute_pcm16_rms(&loud_pcm) > 0.35);
    // Pure low tone (187 Hz) drives center-inner bass bands much higher than outer treble bands.
    let mut low_pcm = Vec::with_capacity(1024);
    for i in 0..512 {
        let s = (2.0 * std::f64::consts::PI * 187.0 * i as f64 / 16000.0).sin();
        low_pcm.extend_from_slice(&((s * 16000.0) as i16).to_le_bytes());
    }
    let low_bands = compute_pcm16_bands(&low_pcm, 16000.0);
    assert!(low_bands[7] > low_bands[0] + 200, "low_bands={low_bands:?}");
    // Pure high tone (4200 Hz) drives outer treble bands much higher than center bass bands.
    let mut high_pcm = Vec::with_capacity(1024);
    for i in 0..512 {
        let s = (2.0 * std::f64::consts::PI * 4200.0 * i as f64 / 16000.0).sin();
        high_pcm.extend_from_slice(&((s * 16000.0) as i16).to_le_bytes());
    }
    let high_bands = compute_pcm16_bands(&high_pcm, 16000.0);
    assert!(
        high_bands[0] > high_bands[8] + 200,
        "high_bands={high_bands:?}"
    );
    // Realistic quiet-to-normal echo-cancelled mic speech (~0.030 RMS, amp 1400) should animate vividly.
    let mut mic_pcm = Vec::with_capacity(1024);
    for i in 0..512 {
        let s = (2.0 * std::f64::consts::PI * 260.0 * i as f64 / 16000.0).sin();
        mic_pcm.extend_from_slice(&((s * 1400.0) as i16).to_le_bytes());
    }
    let mic_bands = compute_pcm16_bands(&mic_pcm, 16000.0);
    let mic_peak = mic_bands.iter().copied().max().unwrap_or(0);
    assert!(mic_peak >= 300, "mic_bands={mic_bands:?} peak={mic_peak}");
    let wrapped = wrap_pcm16_as_wav(&[0u8; 48000], 24000);
    assert!((parse_wav_duration_bytes(&wrapped).unwrap() - 1.0).abs() < 0.001);
    assert!(find_voice_mode("live").is_some());

    // Live API toolCall parsing + LiveTalk setup declares safe voice tools (LiveTranslate does not).
    let tc_frame = json!({
        "toolCall": {
            "functionCalls": [
                { "id": "call-1", "name": "start_recording", "args": { "diarize": true, "title": "Sprint sync" } }
            ]
        }
    })
    .to_string();
    let tc_events = parse_live_server_message(&tc_frame);
    assert_eq!(
        tc_events,
        vec![ParsedLiveEvent::ToolCall(vec![LiveFunctionCall {
            id: "call-1".to_string(),
            name: "start_recording".to_string(),
            args: json!({ "diarize": true, "title": "Sprint sync" }),
        }])]
    );
    let live_mode = find_voice_mode("live").expect("live built-in exists");
    let live_setup = build_live_setup_object(&live_mode, None, None, None).unwrap();
    assert_eq!(
        live_setup["contextWindowCompression"]["triggerTokens"],
        36000
    );
    assert_eq!(
        live_setup["contextWindowCompression"]["slidingWindow"]["targetTokens"],
        16000
    );
    assert_eq!(
        live_setup["realtimeInputConfig"]["automaticActivityDetection"]["silenceDurationMs"],
        450
    );
    assert_eq!(
        live_setup["generationConfig"]["thinkingConfig"]["thinkingLevel"],
        "MINIMAL"
    );
    let decls = live_setup["tools"][0]["functionDeclarations"]
        .as_array()
        .expect("LiveTalk setup must declare functionDeclarations");
    assert!(decls.iter().any(|d| d["name"] == "start_recording"));
    assert!(decls.iter().any(|d| d["name"] == "remember_fact"));
    assert!(decls.iter().any(|d| d["name"] == "open_agy_terminal"));
    assert!(decls.iter().any(|d| d["name"] == "send_agy_prompt"));
    assert!(decls.iter().any(|d| d["name"] == "list_workspaces"));
    assert!(decls.iter().any(|d| d["name"] == "switch_workspace"));
    assert!(decls.iter().any(|d| d["name"] == "close_window"));
    assert!(decls.iter().any(|d| d["name"] == "zen_browser"));
    assert!(decls.iter().any(|d| d["name"] == "notch_system"));
    assert!(decls.iter().any(|d| d["name"] == "dev_apps"));
    assert!(decls.iter().any(|d| d["name"] == "hypr_window"));
    assert!(decls.iter().any(|d| d["name"] == "see_screen"));
    assert!(decls.iter().any(|d| d["name"] == "notch_calendar"));
    assert!(decls.iter().any(|d| d["name"] == "control_notch"));
    assert!(decls.iter().any(|d| d["name"] == "get_notch_state"));
    assert!(decls.iter().any(|d| d["name"] == "stop_session"));
    for removed in ["set_volume", "media_control", "open_url", "close_tab"] {
        assert!(
            !decls.iter().any(|d| d["name"] == removed),
            "duplicate legacy tool {removed} should be removed from live declarations"
        );
    }
    let decls_json = serde_json::to_string(decls).expect("serialize declarations");
    assert!(
        decls_json.len() < 22_000,
        "live declarations JSON should stay lean (<22KB), got {} bytes",
        decls_json.len()
    );
    assert_eq!(normalize_notch_page("", false).unwrap(), "current");
    assert_eq!(
        normalize_notch_page("notifications", false).unwrap(),
        "notifs"
    );
    assert_eq!(normalize_notch_page("calendar", false).unwrap(), "calendar");
    assert_eq!(normalize_notch_page("clipboard", false).unwrap(), "clip");
    assert_eq!(normalize_notch_page("tasks", false).unwrap(), "apps");
    assert_eq!(normalize_notch_page("all", true).unwrap(), "all");
    assert!(normalize_notch_page("all", false).is_err());
    assert!(normalize_notch_page("rm -rf /", true).is_err());
    update_notch_context(true, "system", "notifs");
    update_notch_context(true, "focus", "controls");
    update_notch_context(false, "focus", "controls");
    let snap = notch_context_snapshot();
    assert_eq!(snap["lastOpen"], false);
    assert_eq!(snap["lastTab"], "focus");
    assert!(snap["recentTransitions"]
        .as_array()
        .unwrap()
        .iter()
        .any(|v| v == "switched to focus"));
    assert_eq!(
        build_hypr_close_lua(Some("0xabc123")).unwrap(),
        "hl.dsp.window.close({ window = \"address:0xabc123\" })"
    );
    assert_eq!(
        build_hypr_close_tab_lua(Some("0xabc123")).unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"w\", window = \"address:0xabc123\" })"
    );
    assert!(build_hypr_close_lua(Some("0x1); os.execute('x')")).is_err());
    assert_eq!(
        resolve_workspace_target(&json!({ "workspace": 3 })).unwrap(),
        "3"
    );
    assert_eq!(
        resolve_workspace_target(&json!({ "direction": "next" })).unwrap(),
        "e+1"
    );
    assert_eq!(
        resolve_workspace_target(&json!({ "direction": "previous" })).unwrap(),
        "e-1"
    );
    assert_eq!(
        build_hypr_workspace_lua("3", false),
        "hl.dsp.focus({ workspace = 3 })"
    );
    assert_eq!(
        build_hypr_workspace_lua("e+1", false),
        "hl.dsp.focus({ workspace = \"e+1\" })"
    );
    assert_eq!(
        build_hypr_workspace_lua("2", true),
        "hl.dsp.window.move({ workspace = 2 })"
    );
    assert_eq!(
        compute_free_workspaces(&[1, 2, 3]),
        vec![4, 5, 6, 7, 8, 9, 10]
    );
    assert!(resolve_workspace_target(&json!({ "workspace": 99 })).is_err());
    assert_eq!(
        build_open_target_url(&json!({ "site": "youtube" })).unwrap(),
        "https://www.youtube.com"
    );
    assert_eq!(
        build_open_target_url(&json!({ "youtube_search": "lofi hip hop" })).unwrap(),
        "https://www.youtube.com/results?search_query=lofi+hip+hop"
    );
    assert!(resolve_project_dir_in_home(Some("../etc")).is_err());
    let trans_mode = find_voice_mode("translate").expect("translate built-in exists");
    let trans_setup = build_live_setup_object(&trans_mode, None, Some("th"), None).unwrap();
    assert!(trans_setup.get("tools").is_none());
    assert!(resolve_safe_app_binary("rm -rf /").is_none());
    assert!(crate::chat::storage::is_valid_secret_provider(
        "gemini_free"
    ));
    assert!(is_gemini_quota_error("HTTP 429 Too Many Requests"));
    assert!(is_gemini_quota_error("RESOURCE_EXHAUSTED: quota exceeded"));
    assert!(is_gemini_quota_error(
        "Live session rejected during setup: WS 1008 quota"
    ));
    assert!(!is_gemini_quota_error(
        "API key not valid. Please pass a valid API key."
    ));
}

#[test]
fn desktop_awareness_phase1_builders_and_validators() {
    // Hyprland window builders & injection guards
    assert_eq!(
        build_hypr_focus_direction_lua("left").unwrap(),
        "hl.dsp.focus({ direction = \"left\" })"
    );
    assert!(build_hypr_focus_direction_lua("left; os.execute('x')").is_err());
    assert_eq!(
        build_hypr_focus_window_lua("0xdeadbeef").unwrap(),
        "hl.dsp.focus({ window = \"address:0xdeadbeef\" })"
    );
    assert!(build_hypr_focus_window_lua("0x1); bad()").is_err());
    assert_eq!(
        build_hypr_move_window_lua(3, true, Some("0xabc")).unwrap(),
        "hl.dsp.window.move({ workspace = 3, silent = true, window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_hypr_move_window_lua(5, false, None).unwrap(),
        "hl.dsp.window.move({ workspace = 5, silent = false })"
    );
    assert!(build_hypr_move_window_lua(11, false, None).is_err());
    assert_eq!(
        build_hypr_swap_lua("right").unwrap(),
        "hl.dsp.window.swap({ direction = \"right\" })"
    );
    assert_eq!(
        build_hypr_float_lua(None).unwrap(),
        "hl.dsp.window.float({ action = \"toggle\" })"
    );
    assert_eq!(
        build_hypr_float_lua(Some("on")).unwrap(),
        "hl.dsp.window.float({ action = \"set\" })"
    );
    assert_eq!(
        build_hypr_float_lua(Some("off")).unwrap(),
        "hl.dsp.window.float({ action = \"unset\" })"
    );
    assert!(build_hypr_float_lua(Some("boom")).is_err());

    // Hyprland monitor validation, builders & preset inference
    assert!(is_safe_monitor_name("eDP-1"));
    assert!(is_safe_monitor_name("HDMI-A-1"));
    assert!(!is_safe_monitor_name("HDMI\"; bad()"));
    assert_eq!(
        build_hypr_focus_monitor_lua("eDP-1").unwrap(),
        "hl.dsp.focus({ monitor = \"eDP-1\" })"
    );
    assert_eq!(
        build_hypr_focus_monitor_lua("right").unwrap(),
        "hl.dsp.focus({ monitor = \"right\" })"
    );
    assert_eq!(
        build_hypr_move_workspace_to_monitor_lua(Some(2), "HDMI-A-1").unwrap(),
        "hl.dsp.workspace.move({ workspace = 2, monitor = \"HDMI-A-1\" })"
    );
    assert_eq!(
        build_hypr_move_workspace_to_monitor_lua(None, "left").unwrap(),
        "hl.dsp.workspace.move({ monitor = \"left\" })"
    );

    let laptop_only = json!([
        { "name": "eDP-1", "disabled": false, "mirrorOf": "none", "width": 2880, "height": 1800, "refreshRate": 120.0 }
    ]);
    assert_eq!(
        summarize_monitors_json(&laptop_only)["displayMode"],
        "laptop"
    );
    assert_eq!(
        summarize_monitors_json(&laptop_only)["hasExternalMonitor"],
        false
    );

    let extend = json!([
        { "name": "eDP-1", "disabled": false, "mirrorOf": "none" },
        { "name": "HDMI-A-1", "disabled": false, "mirrorOf": "none" }
    ]);
    assert_eq!(summarize_monitors_json(&extend)["displayMode"], "extend");

    let mirror = json!([
        { "name": "eDP-1", "disabled": false, "mirrorOf": "none" },
        { "name": "HDMI-A-1", "disabled": false, "mirrorOf": "eDP-1" }
    ]);
    assert_eq!(summarize_monitors_json(&mirror)["displayMode"], "mirror");

    let external = json!([
        { "name": "eDP-1", "disabled": true, "mirrorOf": "none" },
        { "name": "HDMI-A-1", "disabled": false, "mirrorOf": "none" }
    ]);
    assert_eq!(
        summarize_monitors_json(&external)["displayMode"],
        "external"
    );

    // On-demand grim capture helpers
    assert_eq!(
        build_grim_geometry(10, 20, 800, 600).unwrap(),
        "10,20 800x600"
    );
    assert!(build_grim_geometry(0, 0, 0, 600).is_err());
    assert!(build_grim_geometry(0, 0, 800, -10).is_err());
    assert_eq!(
        build_grim_args(&GrimTarget::Output("eDP-1".into()), "1", "80"),
        vec!["-t", "jpeg", "-q", "80", "-s", "1", "-o", "eDP-1", "-"]
    );
    assert_eq!(
        build_grim_args(&GrimTarget::Geometry("10,20 800x600".into()), "1.5", "86"),
        vec![
            "-t",
            "jpeg",
            "-q",
            "86",
            "-s",
            "1.5",
            "-g",
            "10,20 800x600",
            "-"
        ]
    );
    assert_eq!(
        build_grim_args(&GrimTarget::All, "1", "80"),
        vec!["-t", "jpeg", "-q", "80", "-s", "1", "-"]
    );
}

#[test]
fn app_integrations_phase2_helpers_and_safety() {
    // Pure-Rust mozLz40\0 decompressor: literals + back-reference match
    // Raw output: "ABCDABCDABCD" (12 bytes)
    // Token 0x44 => 4 literal bytes ("ABCD"), offset 4 (0x04,0x00), match length 4+4=8 bytes
    let mut payload = b"mozLz40\0".to_vec();
    payload.extend_from_slice(&12u32.to_le_bytes());
    payload.push(0x44);
    payload.extend_from_slice(b"ABCD");
    payload.extend_from_slice(&4u16.to_le_bytes());
    assert_eq!(decompress_mozlz4(&payload).unwrap(), b"ABCDABCDABCD");

    // Bad header, truncated, invalid offset, >32 MiB size cap
    assert!(decompress_mozlz4(b"BADMAGIC1234").is_err());
    assert!(decompress_mozlz4(b"mozLz40\0").is_err());
    let mut oversized = b"mozLz40\0".to_vec();
    oversized.extend_from_slice(&(64u32 * 1024 * 1024).to_le_bytes());
    assert!(decompress_mozlz4(&oversized).is_err());
    let mut bad_offset = b"mozLz40\0".to_vec();
    bad_offset.extend_from_slice(&8u32.to_le_bytes());
    bad_offset.push(0x10);
    bad_offset.push(b'A');
    bad_offset.extend_from_slice(&5u16.to_le_bytes()); // offset > out.len()
    assert!(decompress_mozlz4(&bad_offset).is_err());

    // Zen session tab extraction, sorting & filtering
    let sess = json!({
        "windows": [{
            "selected": 2,
            "tabs": [
                { "index": 1, "pinned": false, "entries": [{ "title": "Docs", "url": "https://docs.rs" }] },
                { "index": 1, "pinned": false, "entries": [{ "title": "YouTube Music", "url": "https://music.youtube.com" }] },
                { "index": 1, "pinned": true,  "entries": [{ "title": "GitHub NOVA", "url": "https://github.com/0NGKUNG/NOVA" }] }
            ]
        }]
    });
    let all_tabs = extract_zen_tabs_from_session(&sess, None, 10);
    assert_eq!(all_tabs["count"], 3);
    assert_eq!(all_tabs["tabs"][0]["title"], "YouTube Music");
    assert_eq!(all_tabs["tabs"][0]["active"], true);
    assert_eq!(all_tabs["tabs"][1]["title"], "GitHub NOVA");
    assert_eq!(all_tabs["tabs"][1]["pinned"], true);
    let filtered = extract_zen_tabs_from_session(&sess, Some("docs"), 10);
    assert_eq!(filtered["count"], 1);

    // Zen shortcut Lua builder & validation
    assert_eq!(
        build_zen_shortcut_lua("new_tab", "0xabc").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"t\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_zen_shortcut_lua("prev_tab", "0xabc").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL SHIFT\", key = \"Tab\", window = \"address:0xabc\" })"
    );
    assert!(build_zen_shortcut_lua("bad_cmd", "0xabc").is_err());
    assert!(build_zen_shortcut_lua("new_tab", "0x1); os.execute()").is_err());
    assert_eq!(
        build_zen_switch_tab_lua(6, "0xabc").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"ALT\", key = \"6\", window = \"address:0xabc\" })"
    );
    assert!(build_zen_switch_tab_lua(0, "0xabc").is_err());
    assert!(build_zen_switch_tab_lua(10, "0xabc").is_err());
    assert_eq!(
        build_browser_switch_tab_lua(2, "0xabc", "Chromium").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"2\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_browser_switch_tab_lua(3, "0xabc", "brave-browser").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"3\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_browser_switch_tab_lua(4, "0xabc", "google-chrome").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"4\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_browser_switch_tab_lua(1, "0xabc", "zen").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"ALT\", key = \"1\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_browser_switch_tab_lua(5, "0xabc", "firefox").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"ALT\", key = \"5\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_zen_shortcut_lua("address_bar", "0xabc").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"l\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_zen_shortcut_lua("back", "0xabc").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"ALT\", key = \"Left\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_zen_shortcut_lua("forward", "0xabc").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"ALT\", key = \"Right\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_zen_shortcut_lua("find", "0xabc").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"f\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_zen_shortcut_lua("new_window", "0xabc").unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"n\", window = \"address:0xabc\" })"
    );

    // Path & secret safety + voice note filename safety
    assert!(is_sensitive_path(std::path::Path::new(
        "/tmp/home/.ssh/id_ed25519"
    )));
    assert!(is_sensitive_path(std::path::Path::new(
        "/tmp/home/app/.env.local"
    )));
    assert!(is_sensitive_path(std::path::Path::new(
        "/tmp/home/.local/share/nova/ipc.token"
    )));
    assert!(!is_sensitive_path(std::path::Path::new(
        "/tmp/home/Documents/os_slides.pdf"
    )));
    assert!(is_safe_note_filename("20261227-120000-note.md"));
    assert!(!is_safe_note_filename("../evil.md"));
    assert!(!is_safe_note_filename("sub/note.md"));
    assert!(!is_safe_note_filename("note.txt"));

    // playerctl metadata parsing & seek arg builder
    let sample = "mpv\tPaused\tArtist A\tSong A\t15000000\t120000000\nfirefox\tPlaying\tmilet\tFly High\t65000000\t249000000\n";
    let parsed = parse_playerctl_metadata(sample);
    assert_eq!(parsed["count"], 2);
    assert_eq!(parsed["activePlayer"]["player"], "firefox");
    assert_eq!(parsed["activePlayer"]["positionText"], "1:05");
    assert_eq!(parsed["activePlayer"]["lengthText"], "4:09");
    assert_eq!(
        build_playerctl_seek_args(Some(15), None, Some("firefox")).unwrap(),
        vec!["-p", "firefox", "position", "15+"]
    );
    assert_eq!(
        build_playerctl_seek_args(Some(-10), None, None).unwrap(),
        vec!["position", "10-"]
    );
    assert_eq!(
        build_playerctl_seek_args(None, Some(90), None).unwrap(),
        vec!["position", "90"]
    );
    assert!(build_playerctl_seek_args(Some(10), None, Some("mpv; rm")).is_err());
    assert!(build_playerctl_seek_args(Some(0), None, None).is_err());
}

#[test]
fn computer_use_phase3_safety_builders_and_approval_gate() {
    // Hard-blocked password/auth windows
    assert!(is_blocked_window_target(
        "polkit-kde-authentication-agent-1",
        "Authenticate"
    ));
    assert!(is_blocked_window_target("pinentry-gtk", "Passphrase"));
    assert!(is_blocked_window_target("hyprlock", ""));
    assert!(is_blocked_window_target("Bitwarden", "Vault"));
    assert!(is_blocked_window_target("zen", "Unlock Keyring"));
    assert!(!is_blocked_window_target("zen", "GitHub - NOVA"));
    assert!(!is_blocked_window_target(
        "com.github.flxzt.rnote",
        "Lecture 4"
    ));
    assert!(!is_blocked_window_target("kitty", "nvim"));

    // Risk classification
    assert!(!classify_computer_use_risk("move_cursor", None, None, "zen").1);
    assert!(!classify_computer_use_risk("scroll", None, None, "zen").1);
    assert!(!classify_computer_use_risk("hotkey", None, Some("Tab"), "zen").1);
    assert!(!classify_computer_use_risk("hotkey", Some("CTRL"), Some("f"), "zen").1);
    assert!(!classify_computer_use_risk("hotkey", Some("ALT"), Some("Left"), "zen").1);
    assert!(classify_computer_use_risk("hotkey", None, Some("Return"), "zen").1);
    assert!(classify_computer_use_risk("hotkey", Some("CTRL"), Some("w"), "zen").1);
    assert!(classify_computer_use_risk("type_text", None, None, "zen").1);
    assert!(classify_computer_use_risk("click", None, None, "zen").1);
    // Terminals always high-risk and gated (except move_cursor)
    let (lvl, needs, _) = classify_computer_use_risk("hotkey", None, Some("Tab"), "kitty");
    assert_eq!(lvl, "high");
    assert!(needs);
    assert!(!classify_computer_use_risk("move_cursor", None, None, "kitty").1);

    // Hotkey / cursor / ydotool builders
    assert_eq!(
        build_computer_use_hotkey_lua(Some("ctrl+shift"), "t", Some("0xabc")).unwrap(),
        "hl.dsp.send_shortcut({ mods = \"CTRL SHIFT\", key = \"t\", window = \"address:0xabc\" })"
    );
    assert_eq!(
        build_computer_use_hotkey_lua(None, "Escape", None).unwrap(),
        "hl.dsp.send_shortcut({ mods = \"\", key = \"Escape\" })"
    );
    assert!(build_computer_use_hotkey_lua(Some("BADMOD"), "a", None).is_err());
    assert!(build_computer_use_hotkey_lua(None, "a; os.execute()", None).is_err());
    assert!(build_computer_use_hotkey_lua(None, "a", Some("0x1; bad")).is_err());

    assert_eq!(
        build_cursor_move_lua(400, 300).unwrap(),
        "hl.dsp.cursor.move({ x = 400, y = 300 })"
    );
    assert!(build_cursor_move_lua(999_999, 0).is_err());
    assert_eq!(
        build_ydotool_click_args("click").unwrap(),
        vec!["click", "--next-delay", "50", "0xC0"]
    );
    assert_eq!(
        build_ydotool_click_args("double_click").unwrap(),
        vec!["click", "--repeat", "2", "--next-delay", "55", "0xC0"]
    );
    assert_eq!(
        build_ydotool_click_args("right_click").unwrap(),
        vec!["click", "--next-delay", "50", "0xC1"]
    );
    assert_eq!(
        build_ydotool_click_args("middle_click").unwrap(),
        vec!["click", "--next-delay", "50", "0xC2"]
    );
    assert_eq!(
        build_ydotool_scroll_args(0, -5).unwrap(),
        vec!["mousemove", "--wheel", "--", "0", "-5"]
    );
    assert!(build_ydotool_scroll_args(0, 0).is_err());
    assert!(build_ydotool_scroll_args(0, 99).is_err());

    // End-to-end local approval card allow + cancel kill switch
    let core = crate::state::AppCore::new_for_test("cu-approval-test");
    let core_bg = core.clone();
    let handle = std::thread::spawn(move || {
        core_bg.request_local_approval(
            "computer_use:click",
            Some("click (100, 200)".to_string()),
            "zen",
            "medium",
            "Confirm mouse click action",
            std::time::Duration::from_secs(5),
        )
    });
    let mut approval_id = None;
    for _ in 0..50 {
        if let Some(p) = core.inner.lock().unwrap().pending_approvals.first() {
            approval_id = Some(p.id.clone());
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    let id = approval_id.expect("local approval should appear in pending_approvals");
    core.resolve_approval(&id, "allow", None, None, None)
        .unwrap();
    assert!(handle.join().unwrap().unwrap());

    // Kill switch immediately cancels pending local approval
    let core_bg2 = core.clone();
    let handle2 = std::thread::spawn(move || {
        core_bg2.request_local_approval(
            "computer_use:type_text",
            Some("type (5 chars)".to_string()),
            "kitty",
            "high",
            "Input targets terminal",
            std::time::Duration::from_secs(5),
        )
    });
    for _ in 0..50 {
        if !core.inner.lock().unwrap().pending_approvals.is_empty() {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    assert_eq!(core.cancel_local_approvals(), 1);
    assert!(!handle2.join().unwrap().unwrap());
}

#[test]
fn screen_coordinate_mapping_and_voice_confirmation_gate() {
    // 2880x1800 @ scale=2 -> 1440x900 logical
    let mon = json!({
        "x": 0,
        "y": 0,
        "width": 2880,
        "height": 1800,
        "scale": 2.0,
        "transform": 0
    });
    let r = monitor_logical_region(&mon).expect("monitor logical region");
    assert_eq!(
        r,
        CaptureRegion {
            origin_x: 0,
            origin_y: 0,
            width: 1440,
            height: 900,
        }
    );

    // Rotated 90deg monitor swaps logical dimensions
    let mon_rot = json!({
        "x": 1440,
        "y": 0,
        "width": 2880,
        "height": 1800,
        "scale": 2.0,
        "transform": 1
    });
    assert_eq!(
        monitor_logical_region(&mon_rot).unwrap(),
        CaptureRegion {
            origin_x: 1440,
            origin_y: 0,
            width: 900,
            height: 1440,
        }
    );

    // Normalized 0..1000 -> logical pixels
    assert_eq!(map_normalized_coords(500, 500, r).unwrap(), (720, 450));
    assert_eq!(map_normalized_coords(156, 306, r).unwrap(), (225, 275));
    assert_eq!(map_normalized_coords(1000, 1000, r).unwrap(), (1439, 899));
    assert!(map_normalized_coords(1500, 500, r).is_err());

    // Cropped window region offset
    let win_r = CaptureRegion {
        origin_x: 720,
        origin_y: 40,
        width: 700,
        height: 840,
    };
    assert_eq!(map_normalized_coords(500, 500, win_r).unwrap(), (1070, 460));

    // resolve_pointer_coords behavior
    assert_eq!(
        resolve_pointer_coords(500, 500, None, Some(r), None).unwrap(),
        (720, 450, "normalized")
    );
    assert_eq!(
        resolve_pointer_coords(1200, 400, None, Some(r), None).unwrap(),
        (1200, 400, "pixels")
    );
    assert_eq!(
        resolve_pointer_coords(500, 500, Some("pixels"), Some(r), None).unwrap(),
        (500, 500, "pixels")
    );
    assert_eq!(
        resolve_pointer_coords(500, 500, Some("normalized"), None, Some(win_r)).unwrap(),
        (1070, 460, "normalized")
    );

    // Voice confirmation gate returns requiresConfirmation=true with ZERO popup approval cards
    let core = crate::state::AppCore::new_for_test("cu-voice-confirm-test");
    set_computer_use_armed(true, None);
    let call = LiveFunctionCall {
        id: "vc-1".to_string(),
        name: "computer_use".to_string(),
        args: json!({
            "action": "hotkey",
            "mods": "CTRL",
            "key": "w",
        }),
    };
    let outcome = execute_live_tool(&core, &call);
    assert_eq!(outcome.response["ok"], json!(false));
    assert_eq!(outcome.response["requiresConfirmation"], json!(true));
    assert!(core.inner.lock().unwrap().pending_approvals.is_empty());

    let click_call = LiveFunctionCall {
        id: "vc-2".to_string(),
        name: "computer_use".to_string(),
        args: json!({
            "action": "click",
            "x": 500,
            "y": 500,
        }),
    };
    let click_outcome = execute_live_tool(&core, &click_call);
    assert_eq!(click_outcome.response["ok"], json!(false));
    assert_eq!(click_outcome.response["requiresConfirmation"], json!(true));
    assert!(core.inner.lock().unwrap().pending_approvals.is_empty());
}

#[test]
fn live_tool_declarations_have_no_empty_enum_values() {
    fn check(val: &Value, path: &str) {
        match val {
            Value::Object(map) => {
                for (k, v) in map {
                    let next = format!("{path}.{k}");
                    if k == "enum" {
                        let arr = v
                            .as_array()
                            .unwrap_or_else(|| panic!("{next} must be an array"));
                        assert!(!arr.is_empty(), "{next} must not be empty");
                        for (i, item) in arr.iter().enumerate() {
                            let s = item
                                .as_str()
                                .unwrap_or_else(|| panic!("{next}[{i}] must be a string"));
                            assert!(!s.trim().is_empty(), "{next}[{i}] cannot be empty");
                        }
                    } else {
                        check(v, &next);
                    }
                }
            }
            Value::Array(arr) => {
                for (i, v) in arr.iter().enumerate() {
                    check(v, &format!("{path}[{i}]"));
                }
            }
            _ => {}
        }
    }
    check(&Value::Array(live_function_declarations()), "declarations");
}

#[test]
fn discovers_wayland_socket_and_hyprland_signature() {
    let base = std::env::temp_dir().join(format!("nova-env-test-{}", uuid::Uuid::new_v4()));
    let hypr_good = base.join("hypr/sig-good");
    let hypr_empty = base.join("hypr/sig-empty");
    std::fs::create_dir_all(&hypr_good).unwrap();
    std::fs::create_dir_all(&hypr_empty).unwrap();

    std::fs::write(base.join("wayland-1.lock"), b"").unwrap();
    std::fs::write(base.join("wayland-1"), b"").unwrap();
    std::fs::write(hypr_good.join(".socket.sock"), b"").unwrap();

    assert_eq!(
        live_tools::discover_wayland_socket(&base).as_deref(),
        Some("wayland-1")
    );
    assert_eq!(
        live_tools::discover_hyprland_signature(&base).as_deref(),
        Some("sig-good")
    );

    let _ = std::fs::remove_dir_all(&base);
}

#[test]
fn extracts_startup_speech_with_preroll_and_skips_pure_silence() {
    use std::collections::VecDeque;

    let make_chunk = |sample: i16| -> Vec<u8> {
        let mut v = Vec::with_capacity(640);
        let bytes = sample.to_le_bytes();
        for _ in 0..320 {
            v.extend_from_slice(&bytes);
        }
        v
    };

    // 1. Pure silence -> nothing flushed, last 3 chunks kept as pre-roll
    let mut silent = VecDeque::new();
    for i in 0..5 {
        silent.push_back(make_chunk(i));
    }
    let (send, pre) = live::extract_startup_speech_chunks(&silent, 0.012, 3);
    assert!(send.is_empty());
    assert_eq!(pre.len(), 3);
    assert_eq!(pre[0], make_chunk(2));

    // 2. Silence followed by speech -> 3 pre-roll chunks + speech from onset
    let mut mixed = VecDeque::new();
    for _ in 0..5 {
        mixed.push_back(make_chunk(0));
    }
    mixed.push_back(make_chunk(2000)); // ~0.061 RMS
    mixed.push_back(make_chunk(100)); // tail after speech onset
    let (send2, pre2) = live::extract_startup_speech_chunks(&mixed, 0.012, 3);
    assert_eq!(send2.len(), 5); // indices 2,3,4 (pre-roll) + 5 (speech) + 6 (tail)
    assert_eq!(send2[3], make_chunk(2000));
    assert!(pre2.is_empty());

    // 3. Immediate speech at chunk 0 -> sends all chunks from index 0
    let mut immediate = VecDeque::new();
    immediate.push_back(make_chunk(1500));
    immediate.push_back(make_chunk(0));
    let (send3, pre3) = live::extract_startup_speech_chunks(&immediate, 0.012, 3);
    assert_eq!(send3.len(), 2);
    assert!(pre3.is_empty());
}

#[test]
fn parses_session_resumption_update_frames() {
    let ok_frame = json!({
        "sessionResumptionUpdate": {
            "newHandle": "handle-abc-123",
            "resumable": true
        }
    })
    .to_string();
    assert_eq!(
        parse_live_server_message(&ok_frame),
        vec![ParsedLiveEvent::SessionResumption {
            handle: Some("handle-abc-123".to_string()),
            resumable: true,
        }]
    );

    let non_resumable = json!({
        "sessionResumptionUpdate": {
            "newHandle": "",
            "resumable": false
        }
    })
    .to_string();
    assert_eq!(
        parse_live_server_message(&non_resumable),
        vec![ParsedLiveEvent::SessionResumption {
            handle: None,
            resumable: false,
        }]
    );
}

#[test]
fn closed_loop_computer_use_settle_clamp_and_stale_capture_guard() {
    use live_tools::{clamp_settle_ms, validate_capture_freshness, CaptureContext};

    // settle_ms clamping
    assert_eq!(clamp_settle_ms(None), 200);
    assert_eq!(clamp_settle_ms(Some(-50)), 0);
    assert_eq!(clamp_settle_ms(Some(0)), 0);
    assert_eq!(clamp_settle_ms(Some(350)), 350);
    assert_eq!(clamp_settle_ms(Some(9999)), 2000);

    let win_region = CaptureRegion {
        origin_x: 100,
        origin_y: 80,
        width: 800,
        height: 600,
    };
    let win_ctx = CaptureContext {
        region: win_region,
        target_kind: "active_window".to_string(),
        monitor_name: None,
        window_address: Some("0xabc123".to_string()),
        marks: Vec::new(),
    };

    // Same window & region -> fresh
    assert!(validate_capture_freshness(&win_ctx, Some("0xabc123"), Some(win_region)).is_ok());

    // Different active window -> stale
    let err_win = validate_capture_freshness(&win_ctx, Some("0xdef456"), Some(win_region))
        .expect_err("window change should be stale");
    assert!(err_win.contains("window changed"));

    // Moved/resized region -> stale
    let moved_region = CaptureRegion {
        origin_x: 120,
        origin_y: 80,
        width: 800,
        height: 600,
    };
    let err_reg = validate_capture_freshness(&win_ctx, Some("0xabc123"), Some(moved_region))
        .expect_err("region change should be stale");
    assert!(err_reg.contains("region changed"));

    // Screen capture ignores active-window focus switches as long as monitor region matches
    let scr_region = CaptureRegion {
        origin_x: 0,
        origin_y: 0,
        width: 1920,
        height: 1080,
    };
    let scr_ctx = CaptureContext {
        region: scr_region,
        target_kind: "screen".to_string(),
        monitor_name: Some("eDP-1".to_string()),
        window_address: None,
        marks: Vec::new(),
    };
    assert!(validate_capture_freshness(&scr_ctx, Some("0xother"), Some(scr_region)).is_ok());
    assert!(validate_capture_freshness(&scr_ctx, Some("0xother"), Some(moved_region)).is_err());
}

#[test]
fn precision_click_zoom_region_marks_and_schema() {
    use live_tools::{
        compute_zoom_region, find_last_mark, live_function_declarations, record_capture_context,
        CaptureContext, ScreenMark,
    };

    let screen = CaptureRegion {
        origin_x: 0,
        origin_y: 0,
        width: 1440,
        height: 900,
    };

    // Centered zoom (default size 300 -> 432x270)
    let z_mid = compute_zoom_region(screen, 500, 500, 300).unwrap();
    assert_eq!(z_mid.width, 432);
    assert_eq!(z_mid.height, 270);
    assert_eq!(z_mid.origin_x, 504);
    assert_eq!(z_mid.origin_y, 315);

    // Corner clamping at (0,0) and (1000,1000)
    let z_tl = compute_zoom_region(screen, 0, 0, 300).unwrap();
    assert_eq!(z_tl.origin_x, 0);
    assert_eq!(z_tl.origin_y, 0);
    let z_br = compute_zoom_region(screen, 1000, 1000, 300).unwrap();
    assert_eq!(z_br.origin_x + z_br.width, 1440);
    assert_eq!(z_br.origin_y + z_br.height, 900);

    // Size clamping (120..600)
    let z_small = compute_zoom_region(screen, 500, 500, 10).unwrap();
    assert_eq!(z_small.width, (1440.0_f64 * 0.12).round() as i64);
    let z_large = compute_zoom_region(screen, 500, 500, 999).unwrap();
    assert_eq!(z_large.width, (1440.0_f64 * 0.60).round() as i64);

    // Out-of-range coordinates rejected
    assert!(compute_zoom_region(screen, -5, 500, 300).is_err());
    assert!(compute_zoom_region(screen, 500, 1001, 300).is_err());

    // ScreenMark center & find_last_mark round-trip
    let mark = ScreenMark {
        id: 7,
        role: "push button".to_string(),
        name: "Play".to_string(),
        x: 100,
        y: 200,
        w: 40,
        h: 20,
    };
    assert_eq!(mark.center(), (120, 210));
    record_capture_context(CaptureContext {
        region: screen,
        target_kind: "screen".to_string(),
        monitor_name: Some("eDP-1".to_string()),
        window_address: None,
        marks: vec![mark.clone()],
    });
    assert_eq!(find_last_mark(7), Some(mark));
    assert_eq!(find_last_mark(99), None);

    // Schema declarations expose zoom & Set-of-Mark fields
    let decls = live_function_declarations();
    let see = decls.iter().find(|d| d["name"] == "see_screen").unwrap();
    let targets = see["parameters"]["properties"]["target"]["enum"]
        .as_array()
        .unwrap();
    assert!(targets.iter().any(|v| v == "zoom"));
    assert!(see["parameters"]["properties"].get("zoom_x").is_some());
    assert!(see["parameters"]["properties"].get("zoom_y").is_some());
    assert!(see["parameters"]["properties"].get("marks").is_some());

    let cu = decls.iter().find(|d| d["name"] == "computer_use").unwrap();
    assert!(cu["parameters"]["properties"].get("element_id").is_some());
    assert!(cu["parameters"]["properties"].get("target").is_some());
    assert!(see["parameters"]["properties"].get("question").is_some());
    assert!(see["parameters"]["properties"].get("analyze").is_some());
}

#[test]
fn vision_grounding_parser_ppm_diff_and_smart_confirm() {
    use live_tools::{
        classify_computer_use_risk_smart, compute_ppm_diff_pct, is_destructive_target_label,
        parse_grounded_box_json, parse_json_object_tolerant,
    };

    let region = CaptureRegion {
        origin_x: 100,
        origin_y: 50,
        width: 1000,
        height: 500,
    };

    // Fence-wrapped JSON parsing + valid box mapping
    let fenced = "```json\n{\"found\":true,\"box_2d\":[200,300,600,700],\"label\":\"2nd video\",\"element_type\":\"video\",\"confidence\":\"high\",\"destructive\":false,\"reason\":\"\"}\n```";
    let val = parse_json_object_tolerant(fenced).unwrap();
    let g = parse_grounded_box_json(&val, region, "gemini-helium").unwrap();
    assert!(g.found);
    assert_eq!(g.norm_cx, 500);
    assert_eq!(g.norm_cy, 400);
    assert_eq!(g.logical_x, 600);
    assert_eq!(g.logical_y, 250);
    assert!(!g.destructive);

    // found=false preserves reason
    let miss = parse_grounded_box_json(
        &json!({ "found": false, "box_2d": [0,0,0,0], "reason": "Only settings shown" }),
        region,
        "gemini-helium",
    )
    .unwrap();
    assert!(!miss.found);
    assert_eq!(miss.reason, "Only settings shown");

    // Out-of-bounds / inverted boxes rejected
    assert!(parse_grounded_box_json(
        &json!({ "found": true, "box_2d": [0, 0, 1001, 500] }),
        region,
        "gemini-helium",
    )
    .is_err());
    assert!(parse_grounded_box_json(
        &json!({ "found": true, "box_2d": [500, 100, 200, 300] }),
        region,
        "gemini-helium",
    )
    .is_err());

    // Pure-Rust P6 PPM diff with comment header
    let mut ppm_a = b"P6\n# test frame\n2 1\n255\n".to_vec();
    ppm_a.extend_from_slice(&[0, 0, 0, 255, 255, 255]);
    assert_eq!(compute_ppm_diff_pct(&ppm_a, &ppm_a), Some(0.0));

    let mut ppm_b = b"P6\n2 1\n255\n".to_vec();
    ppm_b.extend_from_slice(&[255, 255, 255, 255, 255, 255]);
    let diff = compute_ppm_diff_pct(&ppm_a, &ppm_b).unwrap();
    assert!((diff - 50.0).abs() < 0.01);

    let mut ppm_wrong_size = b"P6\n1 1\n255\n".to_vec();
    ppm_wrong_size.extend_from_slice(&[0, 0, 0]);
    assert_eq!(compute_ppm_diff_pct(&ppm_a, &ppm_wrong_size), None);

    // EN & TH destructive keyword detection + Smart Confirm matrix
    assert!(is_destructive_target_label("Delete message"));
    assert!(is_destructive_target_label("ปุ่มส่งข้อความ"));
    assert!(is_destructive_target_label("จ่ายเงินตอนนี้"));
    assert!(!is_destructive_target_label("2nd YouTube video thumbnail"));

    // Smart mode allows safe browser click without verbal confirm
    assert!(
        !classify_computer_use_risk_smart(
            "click",
            None,
            None,
            "Chromium",
            Some("2nd YouTube video thumbnail"),
            false,
            false
        )
        .1
    );
    // Smart mode still confirms destructive label or model flag
    assert!(
        classify_computer_use_risk_smart(
            "click",
            None,
            None,
            "Chromium",
            Some("Delete account"),
            false,
            false
        )
        .1
    );
    assert!(
        classify_computer_use_risk_smart("click", None, None, "Chromium", Some("OK"), true, false)
            .1
    );
    // Terminal clicks ALWAYS require confirm even in smart mode
    assert!(
        classify_computer_use_risk_smart("click", None, None, "kitty", Some("tab 2"), false, false)
            .1
    );
    // Strict mode (require_click_confirm=true) confirms safe clicks too
    assert!(
        classify_computer_use_risk_smart(
            "click",
            None,
            None,
            "Chromium",
            Some("2nd YouTube video thumbnail"),
            false,
            true
        )
        .1
    );
}
