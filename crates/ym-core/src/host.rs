use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex as StdMutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use futures_util::{SinkExt, StreamExt};
use tokio::sync::{mpsc, watch, Mutex};
use tokio_tungstenite::{connect_async, tungstenite::Message};
use tracing::{debug, info, warn};
use ym_protocol::{
    derive_session_keys, unwrap_relay_frame, verify_password_proof, wrap_relay_frame, DataPacket,
    DisplayInfo, KeyPair, SessionCipher, SessionKeys, SignalingMessage, StreamConfig,
    VideoFrameHeader,
};

use crate::capture::{create_default_capturer, VirtualCursorState};
use crate::codec::{JpegVideoEncoder, VideoEncoder};
use crate::input::{create_default_injector, InputInjector};
use crate::transport::udp_p2p::probe_udp_endpoint;

const MAX_AUTH_ATTEMPTS: u8 = 5;

#[derive(Debug, Clone)]
pub struct HostConfig {
    pub server_ws_url: String,
    pub server_udp_addr: Option<SocketAddr>,
    pub device_id: String,
    pub password: String,
    pub host_name: String,
    pub default_fps: u8,
    pub default_quality: u8,
    pub virtual_display: bool,
    pub virtual_size: (u16, u16),
}

struct ActiveHostSession {
    keys: SessionKeys,
    cipher: Arc<Mutex<SessionCipher>>,
    authenticated: bool,
    failed_auth_attempts: u8,
    stream_cfg_tx: watch::Sender<StreamConfig>,
    stop_flag: Arc<AtomicBool>,
    display_info: Arc<StdMutex<DisplayInfo>>,
    forwarder_task: Option<tokio::task::JoinHandle<()>>,
}

impl ActiveHostSession {
    fn stop(&mut self) {
        self.stop_flag.store(true, Ordering::Relaxed);
        if let Some(handle) = self.forwarder_task.take() {
            handle.abort();
        }
    }
}

pub struct HostEngine {
    config: HostConfig,
    cursor_state: Arc<StdMutex<VirtualCursorState>>,
    injector: Arc<dyn InputInjector>,
    keypair: KeyPair,
}

impl HostEngine {
    pub fn new(config: HostConfig) -> Self {
        let cursor_state = Arc::new(StdMutex::new(VirtualCursorState::default()));
        let injector = create_default_injector(config.virtual_display, Some(cursor_state.clone()));
        Self {
            config,
            cursor_state,
            injector,
            keypair: KeyPair::generate(),
        }
    }

    pub fn with_injector(config: HostConfig, injector: Arc<dyn InputInjector>) -> Self {
        Self {
            config,
            cursor_state: Arc::new(StdMutex::new(VirtualCursorState::default())),
            injector,
            keypair: KeyPair::generate(),
        }
    }

    pub fn device_id(&self) -> &str {
        &self.config.device_id
    }

    pub async fn run(&self, mut shutdown: watch::Receiver<bool>) -> anyhow::Result<()> {
        let mut backoff = Duration::from_secs(1);

        loop {
            if *shutdown.borrow() {
                return Ok(());
            }

            match self.run_once(&mut shutdown).await {
                Ok(()) => return Ok(()),
                Err(err) => {
                    if *shutdown.borrow() {
                        return Ok(());
                    }
                    warn!(error = %err, retry_in_secs = backoff.as_secs(), "host connection lost, retrying");
                    tokio::select! {
                        _ = tokio::time::sleep(backoff) => {}
                        _ = shutdown.changed() => {
                            if *shutdown.borrow() {
                                return Ok(());
                            }
                        }
                    }
                    backoff = (backoff * 2).min(Duration::from_secs(15));
                }
            }
        }
    }

    async fn run_once(&self, shutdown: &mut watch::Receiver<bool>) -> anyhow::Result<()> {
        let (ws_stream, _) = connect_async(&self.config.server_ws_url).await?;
        info!(server = %self.config.server_ws_url, device_id = %self.config.device_id, "host connected to signaling server");

        let udp_endpoint = match self.config.server_udp_addr {
            Some(addr) => match probe_udp_endpoint(addr, Duration::from_millis(800)).await {
                Ok(ep) => {
                    info!(udp_endpoint = %ep, "discovered UDP rendezvous endpoint");
                    Some(ep)
                }
                Err(err) => {
                    debug!(error = %err, "UDP rendezvous probe skipped/failed");
                    None
                }
            },
            None => None,
        };

        let (mut ws_sink, mut ws_stream) = ws_stream.split();
        let (out_tx, mut out_rx) = mpsc::unbounded_channel::<Message>();

        let writer_task = tokio::spawn(async move {
            while let Some(msg) = out_rx.recv().await {
                if ws_sink.send(msg).await.is_err() {
                    break;
                }
            }
        });

        let register_msg = SignalingMessage::HostRegister {
            device_id: self.config.device_id.clone(),
            host_name: self.config.host_name.clone(),
            os: std::env::consts::OS.into(),
            public_key_b64: self.keypair.public_b64(),
            udp_endpoint,
        };
        send_signaling(&out_tx, &register_msg)?;

        let mut sessions: HashMap<String, ActiveHostSession> = HashMap::new();
        let mut heartbeat = tokio::time::interval(Duration::from_secs(20));
        heartbeat.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

        let result: anyhow::Result<()> = loop {
            tokio::select! {
                _ = shutdown.changed() => {
                    if *shutdown.borrow() {
                        break Ok(());
                    }
                }
                _ = heartbeat.tick() => {
                    let hb = SignalingMessage::Heartbeat { timestamp_ms: now_ms() };
                    let _ = send_signaling(&out_tx, &hb);
                }
                incoming = ws_stream.next() => {
                    let Some(item) = incoming else {
                        break Err(anyhow::anyhow!("server closed websocket"));
                    };
                    let msg = match item {
                        Ok(m) => m,
                        Err(err) => break Err(err.into()),
                    };

                    match msg {
                        Message::Text(text) => {
                            self.handle_signaling_text(&text, &out_tx, &mut sessions).await;
                        }
                        Message::Binary(bytes) => {
                            self.handle_relay_binary(&bytes, &out_tx, &mut sessions).await;
                        }
                        Message::Ping(p) => {
                            let _ = out_tx.send(Message::Pong(p));
                        }
                        Message::Close(_) => {
                            break Err(anyhow::anyhow!("server sent close frame"));
                        }
                        _ => {}
                    }
                }
            }
        };

        for (_, mut session) in sessions.drain() {
            session.stop();
        }
        drop(out_tx);
        writer_task.abort();
        let _ = writer_task.await;
        result
    }

    async fn handle_signaling_text(
        &self,
        text: &str,
        out_tx: &mpsc::UnboundedSender<Message>,
        sessions: &mut HashMap<String, ActiveHostSession>,
    ) {
        let parsed: SignalingMessage = match serde_json::from_str(text) {
            Ok(m) => m,
            Err(err) => {
                warn!(error = %err, "ignoring malformed signaling message");
                return;
            }
        };

        match parsed {
            SignalingMessage::HostRegistered {
                device_id,
                server_version,
                udp_port,
            } => {
                info!(device_id = %device_id, server_version = %server_version, udp_port, "host registration confirmed");
            }
            SignalingMessage::SessionOffer {
                session_id,
                viewer_name,
                viewer_public_key_b64,
                viewer_udp_endpoint: _,
            } => {
                let peer_pub = match KeyPair::decode_public_b64(&viewer_public_key_b64) {
                    Ok(pk) => pk,
                    Err(err) => {
                        warn!(session_id = %session_id, error = %err, "invalid viewer public key");
                        let _ = send_signaling(
                            out_tx,
                            &SignalingMessage::SessionClosed {
                                session_id,
                                reason: "invalid_public_key".into(),
                            },
                        );
                        return;
                    }
                };
                let keys = match derive_session_keys(&self.keypair.secret, &peer_pub, &session_id) {
                    Ok(k) => k,
                    Err(err) => {
                        warn!(session_id = %session_id, error = %err, "key derivation failed");
                        return;
                    }
                };

                let default_cfg = StreamConfig {
                    quality: self.config.default_quality.clamp(10, 100),
                    max_fps: self.config.default_fps.clamp(1, 60),
                    display_index: 0,
                    request_keyframe: true,
                };
                let (cfg_tx, _) = watch::channel(default_cfg);
                let display_info = Arc::new(StdMutex::new(DisplayInfo {
                    index: 0,
                    name: "Pending".into(),
                    width: self.config.virtual_size.0,
                    height: self.config.virtual_size.1,
                    is_primary: true,
                    scale_factor: 1.0,
                }));

                info!(session_id = %session_id, viewer = %viewer_name, "incoming session offer");
                let cipher = Arc::new(Mutex::new(SessionCipher::for_host(&keys)));
                sessions.insert(
                    session_id,
                    ActiveHostSession {
                        keys,
                        cipher,
                        authenticated: false,
                        failed_auth_attempts: 0,
                        stream_cfg_tx: cfg_tx,
                        stop_flag: Arc::new(AtomicBool::new(false)),
                        display_info,
                        forwarder_task: None,
                    },
                );
            }
            SignalingMessage::SessionClosed { session_id, reason } => {
                if let Some(mut s) = sessions.remove(&session_id) {
                    info!(session_id = %session_id, reason = %reason, "session closed by peer/server");
                    s.stop();
                }
            }
            SignalingMessage::HeartbeatAck { .. } => {}
            SignalingMessage::Error { code, message } => {
                warn!(code = %code, message = %message, "signaling error from server");
            }
            _ => {}
        }
    }

    async fn handle_relay_binary(
        &self,
        bytes: &[u8],
        out_tx: &mpsc::UnboundedSender<Message>,
        sessions: &mut HashMap<String, ActiveHostSession>,
    ) {
        let (session_id, encrypted) = match unwrap_relay_frame(bytes) {
            Ok(pair) => pair,
            Err(err) => {
                debug!(error = %err, "ignoring invalid relay frame");
                return;
            }
        };
        let session_id = session_id.to_owned();

        let (cipher_arc, auth_key, already_authed) = {
            let Some(session) = sessions.get(&session_id) else {
                return;
            };
            (
                session.cipher.clone(),
                session.keys.auth_key,
                session.authenticated,
            )
        };

        let plaintext = match cipher_arc.lock().await.decrypt(encrypted) {
            Ok(pt) => pt,
            Err(err) => {
                warn!(session_id = %session_id, error = %err, "failed to decrypt viewer packet");
                return;
            }
        };

        let packet = match DataPacket::decode(&plaintext) {
            Ok(p) => p,
            Err(err) => {
                warn!(session_id = %session_id, error = %err, "failed to decode viewer data packet");
                return;
            }
        };

        if !already_authed {
            match packet {
                DataPacket::AuthRequest {
                    password_proof,
                    client_name,
                    max_fps,
                    quality,
                    ..
                } => {
                    let ok = verify_password_proof(&auth_key, &self.config.password, &password_proof);
                    if !ok {
                        let attempts = {
                            let s = sessions.get_mut(&session_id).expect("session exists");
                            s.failed_auth_attempts = s.failed_auth_attempts.saturating_add(1);
                            s.failed_auth_attempts
                        };
                        let resp = DataPacket::AuthResponse {
                            accepted: false,
                            reason: "invalid_password".into(),
                            host_name: self.config.host_name.clone(),
                            os: std::env::consts::OS.into(),
                            displays: vec![],
                            negotiated_codec: String::new(),
                        };
                        let _ = send_encrypted(&cipher_arc, out_tx, &session_id, &resp).await;
                        warn!(session_id = %session_id, client = %client_name, attempts, "rejected viewer auth");
                        if attempts >= MAX_AUTH_ATTEMPTS {
                            if let Some(mut s) = sessions.remove(&session_id) {
                                s.stop();
                            }
                            let _ = send_signaling(
                                out_tx,
                                &SignalingMessage::SessionClosed {
                                    session_id,
                                    reason: "too_many_failed_attempts".into(),
                                },
                            );
                        }
                        return;
                    }

                    // Initialize capturer to read real/virtual display metadata before responding.
                    let (capturer, is_virtual) = create_default_capturer(
                        self.config.virtual_display,
                        self.config.virtual_size.0,
                        self.config.virtual_size.1,
                        Some(self.cursor_state.clone()),
                    );
                    let display = capturer.display_info();

                    let resp = DataPacket::AuthResponse {
                        accepted: true,
                        reason: if is_virtual {
                            "ok (virtual display)".into()
                        } else {
                            "ok".into()
                        },
                        host_name: self.config.host_name.clone(),
                        os: std::env::consts::OS.into(),
                        displays: vec![display.clone()],
                        negotiated_codec: "jpeg".into(),
                    };
                    if send_encrypted(&cipher_arc, out_tx, &session_id, &resp)
                        .await
                        .is_err()
                    {
                        return;
                    }

                    let Some(session) = sessions.get_mut(&session_id) else {
                        return;
                    };
                    session.authenticated = true;
                    *session.display_info.lock().unwrap_or_else(|e| e.into_inner()) = display;
                    let init_cfg = StreamConfig {
                        quality: quality.clamp(10, 100),
                        max_fps: max_fps.clamp(1, 60),
                        display_index: 0,
                        request_keyframe: true,
                    };
                    let _ = session.stream_cfg_tx.send(init_cfg);

                    let cfg_rx = session.stream_cfg_tx.subscribe();
                    let stop_flag = session.stop_flag.clone();
                    let disp_arc = session.display_info.clone();
                    let forwarder = spawn_video_streamer(
                        session_id.clone(),
                        capturer,
                        cfg_rx,
                        stop_flag,
                        disp_arc,
                        cipher_arc,
                        out_tx.clone(),
                    );
                    session.forwarder_task = Some(forwarder);
                    info!(session_id = %session_id, client = %client_name, is_virtual, "viewer authenticated, streaming started");
                }
                _ => {
                    warn!(session_id = %session_id, "ignoring packet before authentication");
                }
            }
            return;
        }

        match packet {
            DataPacket::Input(event) => {
                let (w, h) = {
                    let s = sessions.get(&session_id).expect("session exists");
                    let info = s.display_info.lock().unwrap_or_else(|e| e.into_inner());
                    (info.width, info.height)
                };
                if let Err(err) = self.injector.apply(&event, w, h) {
                    debug!(session_id = %session_id, error = %err, "input injection error");
                }
            }
            DataPacket::Ping {
                client_timestamp_us,
            } => {
                let pong = DataPacket::Pong {
                    client_timestamp_us,
                    host_timestamp_us: now_us(),
                };
                let _ = send_encrypted(&cipher_arc, out_tx, &session_id, &pong).await;
            }
            DataPacket::StreamConfig(mut cfg) => {
                cfg.quality = cfg.quality.clamp(10, 100);
                cfg.max_fps = cfg.max_fps.clamp(1, 60);
                if let Some(s) = sessions.get(&session_id) {
                    let _ = s.stream_cfg_tx.send(cfg);
                }
            }
            DataPacket::ClipboardSync { text } => {
                debug!(session_id = %session_id, len = text.len(), "received clipboard sync");
            }
            DataPacket::Disconnect { reason } => {
                info!(session_id = %session_id, reason = %reason, "viewer disconnected gracefully");
                if let Some(mut s) = sessions.remove(&session_id) {
                    s.stop();
                }
                let _ = send_signaling(
                    out_tx,
                    &SignalingMessage::SessionClosed { session_id, reason },
                );
            }
            _ => {}
        }
    }
}

fn spawn_video_streamer(
    session_id: String,
    mut capturer: Box<dyn crate::capture::ScreenCapturer>,
    mut cfg_rx: watch::Receiver<StreamConfig>,
    stop_flag: Arc<AtomicBool>,
    display_info: Arc<StdMutex<DisplayInfo>>,
    cipher: Arc<Mutex<SessionCipher>>,
    out_tx: mpsc::UnboundedSender<Message>,
) -> tokio::task::JoinHandle<()> {
    // Bounded channel of size 2 keeps latency tight: stale frames are dropped rather than queued.
    let (frame_tx, mut frame_rx) = mpsc::channel::<DataPacket>(2);
    let stop_for_thread = stop_flag.clone();

    std::thread::Builder::new()
        .name(format!("ym-capture-{}", &session_id[..session_id.len().min(8)]))
        .spawn(move || {
            let mut encoder = JpegVideoEncoder::new();
            let mut seq: u32 = 0;

            while !stop_for_thread.load(Ordering::Relaxed) {
                let tick_start = Instant::now();
                let changed = cfg_rx.has_changed().unwrap_or(false);
                let cfg = if changed {
                    cfg_rx.borrow_and_update().clone()
                } else {
                    cfg_rx.borrow().clone()
                };
                let fps = cfg.max_fps.clamp(1, 60) as u64;
                let frame_interval = Duration::from_micros(1_000_000 / fps);
                let force_keyframe = (changed && cfg.request_keyframe) || seq == 0;

                match capturer.capture() {
                    Ok(frame) => {
                        {
                            let mut info =
                                display_info.lock().unwrap_or_else(|e| e.into_inner());
                            info.width = frame.width;
                            info.height = frame.height;
                        }
                        match encoder.encode(&frame, cfg.quality, force_keyframe) {
                            Ok(Some(encoded)) => {
                                let header = VideoFrameHeader {
                                    codec: encoded.codec,
                                    is_keyframe: encoded.is_keyframe,
                                    screen_width: encoded.width,
                                    screen_height: encoded.height,
                                    rect_x: 0,
                                    rect_y: 0,
                                    rect_w: encoded.width,
                                    rect_h: encoded.height,
                                    timestamp_us: now_us(),
                                    frame_seq: seq,
                                };
                                seq = seq.wrapping_add(1);
                                let packet = DataPacket::VideoFrame {
                                    header,
                                    payload: encoded.data,
                                };
                                // Non-blocking send drops frame if consumer is busy, minimizing lag.
                                let _ = frame_tx.try_send(packet);
                            }
                            Ok(None) => {}
                            Err(err) => {
                                debug!(error = %err, "frame encode error");
                            }
                        }
                    }
                    Err(err) => {
                        warn!(error = %err, "screen capture error");
                        std::thread::sleep(Duration::from_millis(100));
                    }
                }

                let elapsed = tick_start.elapsed();
                if elapsed < frame_interval {
                    std::thread::sleep(frame_interval - elapsed);
                }
            }
        })
        .expect("spawn capture thread");

    tokio::spawn(async move {
        while !stop_flag.load(Ordering::Relaxed) {
            let Some(packet) = frame_rx.recv().await else {
                break;
            };
            if send_encrypted(&cipher, &out_tx, &session_id, &packet)
                .await
                .is_err()
            {
                break;
            }
        }
        stop_flag.store(true, Ordering::Relaxed);
    })
}

async fn send_encrypted(
    cipher: &Arc<Mutex<SessionCipher>>,
    out_tx: &mpsc::UnboundedSender<Message>,
    session_id: &str,
    packet: &DataPacket,
) -> anyhow::Result<()> {
    let plaintext = packet.encode()?;
    let encrypted = cipher.lock().await.encrypt(&plaintext)?;
    let wrapped = wrap_relay_frame(session_id, &encrypted)?;
    out_tx
        .send(Message::Binary(wrapped))
        .map_err(|_| anyhow::anyhow!("websocket sender closed"))?;
    Ok(())
}

fn send_signaling(
    out_tx: &mpsc::UnboundedSender<Message>,
    msg: &SignalingMessage,
) -> anyhow::Result<()> {
    let text = serde_json::to_string(msg)?;
    out_tx
        .send(Message::Text(text))
        .map_err(|_| anyhow::anyhow!("websocket sender closed"))?;
    Ok(())
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64
}

fn now_us() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_micros() as u64
}
