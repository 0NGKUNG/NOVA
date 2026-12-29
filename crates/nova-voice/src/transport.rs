//! WebSocket live transport (header-authenticated) and PipeWire/in-memory AudioBridge.

use crate::audio_io::{
    resolve_echo_cancel_sink, resolve_live_mic_target, spawn_live_pcm_player_with_sink,
    spawn_live_pcm_recorder_with_target,
};
use futures_util::stream::{SplitSink, SplitStream};
use futures_util::{SinkExt, StreamExt};
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::process::Child;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::HeaderValue;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream};

pub const DEFAULT_LIVE_WS_URL: &str = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent";

/// Incoming frame from a Live WebSocket transport.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LiveFrame {
    Text(String),
    Close { code: u16, reason: String },
}

/// Header-authenticated WebSocket connection wrapper for Gemini Live.
pub struct WsLiveConnection {
    write: SplitSink<WebSocketStream<MaybeTlsStream<TcpStream>>, Message>,
    read: SplitStream<WebSocketStream<MaybeTlsStream<TcpStream>>>,
}

impl WsLiveConnection {
    /// Connects to `ws_url` using `x-goog-api-key` header authentication (never leaks keys in URLs).
    pub async fn connect_with_header_auth(
        ws_url: &str,
        api_key: &str,
        timeout: Duration,
    ) -> Result<Self, String> {
        let mut req = ws_url
            .into_client_request()
            .map_err(|e| format!("Invalid WebSocket request URL: {e}"))?;
        if !api_key.is_empty() {
            let val = HeaderValue::from_str(api_key)
                .map_err(|e| format!("Invalid API key header value: {e}"))?;
            req.headers_mut().insert("x-goog-api-key", val);
        }
        let (ws_stream, _) = tokio::time::timeout(timeout, tokio_tungstenite::connect_async(req))
            .await
            .map_err(|_| "connect timed out.".to_string())?
            .map_err(|e| format!("connect failed: {e}"))?;
        let (write, read) = ws_stream.split();
        Ok(Self { write, read })
    }

    pub async fn send_text(&mut self, text: String) -> Result<(), String> {
        self.write
            .send(Message::Text(text))
            .await
            .map_err(|e| format!("{e}"))
    }

    pub async fn recv_frame(&mut self) -> Option<Result<LiveFrame, String>> {
        loop {
            match self.read.next().await? {
                Ok(Message::Text(t)) => return Some(Ok(LiveFrame::Text(t))),
                Ok(Message::Binary(b)) => {
                    if let Ok(t) = String::from_utf8(b) {
                        return Some(Ok(LiveFrame::Text(t)));
                    }
                }
                Ok(Message::Close(cf)) => {
                    let (code, reason) = match cf {
                        Some(frame) => {
                            let c: u16 = frame.code.into();
                            (c, frame.reason.to_string())
                        }
                        None => (0, String::new()),
                    };
                    return Some(Ok(LiveFrame::Close { code, reason }));
                }
                Ok(Message::Ping(_)) | Ok(Message::Pong(_)) | Ok(Message::Frame(_)) => continue,
                Err(e) => return Some(Err(format!("{e}"))),
            }
        }
    }

    pub async fn close(&mut self) {
        let _ = self.write.close().await;
    }
}

/// Abstracts live microphone input and speaker playback (PipeWire in production, duplex streams in tests).
pub struct AudioBridge {
    mic: Option<Box<dyn AsyncRead + Unpin + Send>>,
    speaker: Option<Box<dyn AsyncWrite + Unpin + Send>>,
    recorder: Option<Child>,
    player: Option<Child>,
    echo_cancel_active: bool,
    echo_cancel_sink: Option<String>,
    pipewire_backed: bool,
}

impl AudioBridge {
    /// Resolves PipeWire targets once on Tokio's blocking pool and spawns `pw-record` / `pw-play`.
    pub async fn open_pipewire() -> Result<Self, String> {
        let (live_mic_target, echo_cancel_sink) =
            tokio::task::spawn_blocking(|| (resolve_live_mic_target(), resolve_echo_cancel_sink()))
                .await
                .unwrap_or((None, None));
        let echo_cancel_active = live_mic_target.as_deref() == Some("nova_voice_clean");

        let mut recorder = spawn_live_pcm_recorder_with_target(live_mic_target.as_deref())?;
        let mic: Option<Box<dyn AsyncRead + Unpin + Send>> = recorder
            .stdout
            .take()
            .map(|s| Box::new(s) as Box<dyn AsyncRead + Unpin + Send>);

        let mut player = match spawn_live_pcm_player_with_sink(echo_cancel_sink.as_deref()) {
            Ok(c) => c,
            Err(e) => {
                let _ = recorder.kill().await;
                return Err(e);
            }
        };
        let speaker: Option<Box<dyn AsyncWrite + Unpin + Send>> = player
            .stdin
            .take()
            .map(|s| Box::new(s) as Box<dyn AsyncWrite + Unpin + Send>);

        Ok(Self {
            mic,
            speaker,
            recorder: Some(recorder),
            player: Some(player),
            echo_cancel_active,
            echo_cancel_sink,
            pipewire_backed: true,
        })
    }

    /// Creates an in-memory `AudioBridge` for deterministic async tests without PipeWire.
    pub fn from_streams(
        mic: Box<dyn AsyncRead + Unpin + Send>,
        speaker: Box<dyn AsyncWrite + Unpin + Send>,
        echo_cancel_active: bool,
    ) -> Self {
        Self {
            mic: Some(mic),
            speaker: Some(speaker),
            recorder: None,
            player: None,
            echo_cancel_active,
            echo_cancel_sink: None,
            pipewire_backed: false,
        }
    }

    pub fn echo_cancel_active(&self) -> bool {
        self.echo_cancel_active
    }

    pub async fn read_mic(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        match self.mic.as_mut() {
            Some(reader) => reader.read(buf).await,
            None => std::future::pending().await,
        }
    }

    pub fn disable_mic(&mut self) {
        self.mic = None;
    }

    pub async fn write_speaker(&mut self, pcm: &[u8]) {
        if let Some(writer) = self.speaker.as_mut() {
            let _ = writer.write_all(pcm).await;
        }
    }

    /// Flushes queued speaker playback immediately on barge-in or server interruption.
    pub async fn flush_speaker_restart(&mut self) {
        if !self.pipewire_backed {
            return;
        }
        self.speaker = None;
        if let Some(mut old_p) = self.player.take() {
            let _ = old_p.kill().await;
        }
        if let Ok(mut new_p) = spawn_live_pcm_player_with_sink(self.echo_cancel_sink.as_deref()) {
            self.speaker = new_p
                .stdin
                .take()
                .map(|s| Box::new(s) as Box<dyn AsyncWrite + Unpin + Send>);
            self.player = Some(new_p);
        }
    }

    pub async fn shutdown(&mut self) {
        self.mic = None;
        if let Some(mut rec) = self.recorder.take() {
            let _ = rec.kill().await;
        }
        self.speaker = None;
        if let Some(mut play) = self.player.take() {
            let _ = play.kill().await;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::net::TcpListener;
    use tokio_tungstenite::tungstenite::handshake::server::{Request, Response};

    #[tokio::test]
    async fn header_auth_sends_api_key_in_header_not_url() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let url = format!("ws://{addr}/ws");

        let server = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let mut seen_header = None;
            let mut seen_uri = String::new();
            #[allow(clippy::result_large_err)]
            let ws =
                tokio_tungstenite::accept_hdr_async(stream, |req: &Request, resp: Response| {
                    seen_uri = req.uri().to_string();
                    seen_header = req
                        .headers()
                        .get("x-goog-api-key")
                        .and_then(|v| v.to_str().ok())
                        .map(str::to_string);
                    Ok(resp)
                })
                .await
                .unwrap();
            let (mut write, mut read) = ws.split();
            if let Some(Ok(Message::Text(t))) = read.next().await {
                write
                    .send(Message::Text(format!("echo:{t}")))
                    .await
                    .unwrap();
            }
            (seen_uri, seen_header)
        });

        let mut conn = WsLiveConnection::connect_with_header_auth(
            &url,
            "secret-header-key",
            Duration::from_secs(5),
        )
        .await
        .unwrap();
        conn.send_text("hello".to_string()).await.unwrap();
        let reply = conn.recv_frame().await.unwrap().unwrap();
        assert_eq!(reply, LiveFrame::Text("echo:hello".to_string()));
        conn.close().await;

        let (uri, header) = server.await.unwrap();
        assert_eq!(uri, "/ws");
        assert!(!uri.contains("key="));
        assert_eq!(header.as_deref(), Some("secret-header-key"));
    }
}
