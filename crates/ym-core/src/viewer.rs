use std::time::{SystemTime, UNIX_EPOCH};

use futures_util::{SinkExt, StreamExt};
use tokio::net::TcpStream;
use tokio_tungstenite::{connect_async, tungstenite::Message, MaybeTlsStream, WebSocketStream};
use ym_protocol::{
    compute_password_proof, derive_session_keys, unwrap_relay_frame, wrap_relay_frame, DataPacket,
    DisplayInfo, InputEvent, KeyPair, SessionCipher, SignalingMessage, StreamConfig,
    VideoFrameHeader,
};

use crate::codec::{DecodedFrame, JpegVideoDecoder, VideoDecoder};

#[derive(Debug, Clone)]
pub struct ViewerConfig {
    pub server_ws_url: String,
    pub target_device_id: String,
    pub password: String,
    pub viewer_name: String,
    pub max_fps: u8,
    pub quality: u8,
}

#[derive(Debug, Clone)]
pub struct HostInfo {
    pub session_id: String,
    pub host_name: String,
    pub os: String,
    pub displays: Vec<DisplayInfo>,
    pub negotiated_codec: String,
    pub reason: String,
}

#[derive(Debug, Clone)]
pub enum ViewerEvent {
    Frame {
        header: VideoFrameHeader,
        frame: DecodedFrame,
    },
    Pong {
        rtt_us: u64,
    },
    Clipboard(String),
    Disconnected(String),
}

pub struct ViewerSession {
    ws: WebSocketStream<MaybeTlsStream<TcpStream>>,
    session_id: String,
    cipher: SessionCipher,
    decoder: JpegVideoDecoder,
    host_info: HostInfo,
}

impl ViewerSession {
    pub async fn connect(config: ViewerConfig) -> anyhow::Result<Self> {
        let (mut ws, _) = connect_async(&config.server_ws_url).await?;
        let keypair = KeyPair::generate();

        let connect_msg = SignalingMessage::ViewerConnect {
            target_device_id: config.target_device_id.clone(),
            viewer_name: config.viewer_name.clone(),
            public_key_b64: keypair.public_b64(),
            udp_endpoint: None,
        };
        ws.send(Message::Text(serde_json::to_string(&connect_msg)?))
            .await?;

        let (session_id, host_pub_b64) = loop {
            let Some(item) = ws.next().await else {
                anyhow::bail!("server closed connection during pairing");
            };
            match item? {
                Message::Text(text) => {
                    let msg: SignalingMessage = serde_json::from_str(&text)?;
                    match msg {
                        SignalingMessage::SessionPaired {
                            session_id,
                            host_public_key_b64,
                            ..
                        } => break (session_id, host_public_key_b64),
                        SignalingMessage::Error { code, message } => {
                            anyhow::bail!("signaling error ({code}): {message}");
                        }
                        _ => {}
                    }
                }
                Message::Close(_) => anyhow::bail!("connection closed during pairing"),
                _ => {}
            }
        };

        let host_pub = KeyPair::decode_public_b64(&host_pub_b64)?;
        let keys = derive_session_keys(&keypair.secret, &host_pub, &session_id)?;
        let mut cipher = SessionCipher::for_viewer(&keys);

        let proof = compute_password_proof(&keys.auth_key, &config.password);
        let auth_req = DataPacket::AuthRequest {
            password_proof: proof,
            client_name: config.viewer_name,
            preferred_codecs: vec!["jpeg".into()],
            max_fps: config.max_fps.clamp(1, 60),
            quality: config.quality.clamp(10, 100),
        };
        send_encrypted(&mut ws, &mut cipher, &session_id, &auth_req).await?;

        let host_info = loop {
            let Some(item) = ws.next().await else {
                anyhow::bail!("server closed connection during auth");
            };
            match item? {
                Message::Binary(bytes) => {
                    let (sid, enc) = unwrap_relay_frame(&bytes)?;
                    if sid != session_id {
                        continue;
                    }
                    let pt = cipher.decrypt(enc)?;
                    if let DataPacket::AuthResponse {
                        accepted,
                        reason,
                        host_name,
                        os,
                        displays,
                        negotiated_codec,
                    } = DataPacket::decode(&pt)?
                    {
                        if !accepted {
                            anyhow::bail!("authentication rejected: {reason}");
                        }
                        break HostInfo {
                            session_id: session_id.clone(),
                            host_name,
                            os,
                            displays,
                            negotiated_codec,
                            reason,
                        };
                    }
                }
                Message::Text(text) => {
                    if let Ok(SignalingMessage::SessionClosed { reason, .. }) =
                        serde_json::from_str(&text)
                    {
                        anyhow::bail!("session closed during auth: {reason}");
                    }
                }
                Message::Close(_) => anyhow::bail!("connection closed during auth"),
                _ => {}
            }
        };

        Ok(Self {
            ws,
            session_id,
            cipher,
            decoder: JpegVideoDecoder::new(),
            host_info,
        })
    }

    pub fn host_info(&self) -> &HostInfo {
        &self.host_info
    }

    pub async fn send_input(&mut self, event: InputEvent) -> anyhow::Result<()> {
        send_encrypted(
            &mut self.ws,
            &mut self.cipher,
            &self.session_id,
            &DataPacket::Input(event),
        )
        .await
    }

    pub async fn send_ping(&mut self) -> anyhow::Result<()> {
        send_encrypted(
            &mut self.ws,
            &mut self.cipher,
            &self.session_id,
            &DataPacket::Ping {
                client_timestamp_us: now_us(),
            },
        )
        .await
    }

    pub async fn update_config(&mut self, cfg: StreamConfig) -> anyhow::Result<()> {
        send_encrypted(
            &mut self.ws,
            &mut self.cipher,
            &self.session_id,
            &DataPacket::StreamConfig(cfg),
        )
        .await
    }

    pub async fn send_clipboard(&mut self, text: String) -> anyhow::Result<()> {
        send_encrypted(
            &mut self.ws,
            &mut self.cipher,
            &self.session_id,
            &DataPacket::ClipboardSync { text },
        )
        .await
    }

    pub async fn next_event(&mut self) -> Option<ViewerEvent> {
        loop {
            let item = self.ws.next().await?;
            match item {
                Ok(Message::Binary(bytes)) => {
                    let (sid, enc) = unwrap_relay_frame(&bytes).ok()?;
                    if sid != self.session_id {
                        continue;
                    }
                    let pt = self.cipher.decrypt(enc).ok()?;
                    match DataPacket::decode(&pt).ok()? {
                        DataPacket::VideoFrame { header, payload } => {
                            if let Ok(frame) = self.decoder.decode(&header, &payload) {
                                return Some(ViewerEvent::Frame { header, frame });
                            }
                        }
                        DataPacket::Pong {
                            client_timestamp_us,
                            ..
                        } => {
                            let rtt_us = now_us().saturating_sub(client_timestamp_us);
                            return Some(ViewerEvent::Pong { rtt_us });
                        }
                        DataPacket::ClipboardSync { text } => {
                            return Some(ViewerEvent::Clipboard(text));
                        }
                        DataPacket::Disconnect { reason } => {
                            return Some(ViewerEvent::Disconnected(reason));
                        }
                        _ => {}
                    }
                }
                Ok(Message::Text(text)) => {
                    if let Ok(SignalingMessage::SessionClosed { reason, .. }) =
                        serde_json::from_str(&text)
                    {
                        return Some(ViewerEvent::Disconnected(reason));
                    }
                }
                Ok(Message::Ping(p)) => {
                    let _ = self.ws.send(Message::Pong(p)).await;
                }
                Ok(Message::Close(_)) => {
                    return Some(ViewerEvent::Disconnected("connection_closed".into()));
                }
                Err(err) => {
                    return Some(ViewerEvent::Disconnected(err.to_string()));
                }
                _ => {}
            }
        }
    }

    pub async fn disconnect(mut self) -> anyhow::Result<()> {
        let _ = send_encrypted(
            &mut self.ws,
            &mut self.cipher,
            &self.session_id,
            &DataPacket::Disconnect {
                reason: "viewer_quit".into(),
            },
        )
        .await;
        let _ = self.ws.close(None).await;
        Ok(())
    }
}

async fn send_encrypted(
    ws: &mut WebSocketStream<MaybeTlsStream<TcpStream>>,
    cipher: &mut SessionCipher,
    session_id: &str,
    packet: &DataPacket,
) -> anyhow::Result<()> {
    let plaintext = packet.encode()?;
    let encrypted = cipher.encrypt(&plaintext)?;
    let wrapped = wrap_relay_frame(session_id, &encrypted)?;
    ws.send(Message::Binary(wrapped)).await?;
    Ok(())
}

fn now_us() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_micros() as u64
}
