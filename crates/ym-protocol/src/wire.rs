use serde::{Deserialize, Serialize};

use crate::error::ProtocolError;
use crate::input::InputEvent;
use crate::media::{CodecId, DisplayInfo, StreamConfig, VideoFrameHeader};

pub const VIDEO_FRAME_HEADER_LEN: usize = 26;

const TYPE_AUTH_REQUEST: u8 = 0x01;
const TYPE_AUTH_RESPONSE: u8 = 0x02;
const TYPE_VIDEO_FRAME: u8 = 0x03;
const TYPE_INPUT: u8 = 0x04;
const TYPE_PING: u8 = 0x05;
const TYPE_PONG: u8 = 0x06;
const TYPE_STREAM_CONFIG: u8 = 0x07;
const TYPE_CLIPBOARD_SYNC: u8 = 0x08;
const TYPE_DISCONNECT: u8 = 0x09;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AuthRequestPayload {
    pub password_proof: String,
    pub client_name: String,
    pub preferred_codecs: Vec<String>,
    pub max_fps: u8,
    pub quality: u8,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AuthResponsePayload {
    pub accepted: bool,
    pub reason: String,
    pub host_name: String,
    pub os: String,
    pub displays: Vec<DisplayInfo>,
    pub negotiated_codec: String,
}

#[derive(Debug, Clone, PartialEq)]
pub enum DataPacket {
    AuthRequest {
        password_proof: String,
        client_name: String,
        preferred_codecs: Vec<String>,
        max_fps: u8,
        quality: u8,
    },
    AuthResponse {
        accepted: bool,
        reason: String,
        host_name: String,
        os: String,
        displays: Vec<DisplayInfo>,
        negotiated_codec: String,
    },
    VideoFrame {
        header: VideoFrameHeader,
        payload: Vec<u8>,
    },
    Input(InputEvent),
    Ping {
        client_timestamp_us: u64,
    },
    Pong {
        client_timestamp_us: u64,
        host_timestamp_us: u64,
    },
    StreamConfig(StreamConfig),
    ClipboardSync {
        text: String,
    },
    Disconnect {
        reason: String,
    },
}

#[derive(Debug, Serialize, Deserialize)]
struct ClipboardPayload {
    text: String,
}

#[derive(Debug, Serialize, Deserialize)]
struct DisconnectPayload {
    reason: String,
}

pub fn wrap_relay_frame(
    session_id: &str,
    encrypted_payload: &[u8],
) -> Result<Vec<u8>, ProtocolError> {
    let sid = session_id.as_bytes();
    if sid.len() > u16::MAX as usize {
        return Err(ProtocolError::SessionIdTooLong(sid.len()));
    }
    let mut out = Vec::with_capacity(2 + sid.len() + encrypted_payload.len());
    out.extend_from_slice(&(sid.len() as u16).to_be_bytes());
    out.extend_from_slice(sid);
    out.extend_from_slice(encrypted_payload);
    Ok(out)
}

pub fn unwrap_relay_frame(bytes: &[u8]) -> Result<(&str, &[u8]), ProtocolError> {
    if bytes.len() < 2 {
        return Err(ProtocolError::PacketTooShort {
            expected: 2,
            actual: bytes.len(),
        });
    }
    let sid_len = u16::from_be_bytes([bytes[0], bytes[1]]) as usize;
    if bytes.len() < 2 + sid_len {
        return Err(ProtocolError::PacketTooShort {
            expected: 2 + sid_len,
            actual: bytes.len(),
        });
    }
    let session_id = std::str::from_utf8(&bytes[2..2 + sid_len])?;
    Ok((session_id, &bytes[2 + sid_len..]))
}

impl DataPacket {
    pub fn encode(&self) -> Result<Vec<u8>, ProtocolError> {
        match self {
            DataPacket::AuthRequest {
                password_proof,
                client_name,
                preferred_codecs,
                max_fps,
                quality,
            } => {
                let body = serde_json::to_vec(&AuthRequestPayload {
                    password_proof: password_proof.clone(),
                    client_name: client_name.clone(),
                    preferred_codecs: preferred_codecs.clone(),
                    max_fps: *max_fps,
                    quality: *quality,
                })?;
                Ok(prepend_type(TYPE_AUTH_REQUEST, &body))
            }
            DataPacket::AuthResponse {
                accepted,
                reason,
                host_name,
                os,
                displays,
                negotiated_codec,
            } => {
                let body = serde_json::to_vec(&AuthResponsePayload {
                    accepted: *accepted,
                    reason: reason.clone(),
                    host_name: host_name.clone(),
                    os: os.clone(),
                    displays: displays.clone(),
                    negotiated_codec: negotiated_codec.clone(),
                })?;
                Ok(prepend_type(TYPE_AUTH_RESPONSE, &body))
            }
            DataPacket::VideoFrame { header, payload } => {
                let mut out = Vec::with_capacity(1 + VIDEO_FRAME_HEADER_LEN + payload.len());
                out.push(TYPE_VIDEO_FRAME);
                out.push(header.codec as u8);
                out.push(u8::from(header.is_keyframe));
                out.extend_from_slice(&header.screen_width.to_be_bytes());
                out.extend_from_slice(&header.screen_height.to_be_bytes());
                out.extend_from_slice(&header.rect_x.to_be_bytes());
                out.extend_from_slice(&header.rect_y.to_be_bytes());
                out.extend_from_slice(&header.rect_w.to_be_bytes());
                out.extend_from_slice(&header.rect_h.to_be_bytes());
                out.extend_from_slice(&header.timestamp_us.to_be_bytes());
                out.extend_from_slice(&header.frame_seq.to_be_bytes());
                out.extend_from_slice(payload);
                Ok(out)
            }
            DataPacket::Input(event) => {
                let body = serde_json::to_vec(event)?;
                Ok(prepend_type(TYPE_INPUT, &body))
            }
            DataPacket::Ping {
                client_timestamp_us,
            } => {
                let mut out = Vec::with_capacity(9);
                out.push(TYPE_PING);
                out.extend_from_slice(&client_timestamp_us.to_be_bytes());
                Ok(out)
            }
            DataPacket::Pong {
                client_timestamp_us,
                host_timestamp_us,
            } => {
                let mut out = Vec::with_capacity(17);
                out.push(TYPE_PONG);
                out.extend_from_slice(&client_timestamp_us.to_be_bytes());
                out.extend_from_slice(&host_timestamp_us.to_be_bytes());
                Ok(out)
            }
            DataPacket::StreamConfig(cfg) => {
                let body = serde_json::to_vec(cfg)?;
                Ok(prepend_type(TYPE_STREAM_CONFIG, &body))
            }
            DataPacket::ClipboardSync { text } => {
                let body = serde_json::to_vec(&ClipboardPayload { text: text.clone() })?;
                Ok(prepend_type(TYPE_CLIPBOARD_SYNC, &body))
            }
            DataPacket::Disconnect { reason } => {
                let body = serde_json::to_vec(&DisconnectPayload {
                    reason: reason.clone(),
                })?;
                Ok(prepend_type(TYPE_DISCONNECT, &body))
            }
        }
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, ProtocolError> {
        if bytes.is_empty() {
            return Err(ProtocolError::PacketTooShort {
                expected: 1,
                actual: 0,
            });
        }
        let kind = bytes[0];
        let body = &bytes[1..];

        match kind {
            TYPE_AUTH_REQUEST => {
                let p: AuthRequestPayload = serde_json::from_slice(body)?;
                Ok(DataPacket::AuthRequest {
                    password_proof: p.password_proof,
                    client_name: p.client_name,
                    preferred_codecs: p.preferred_codecs,
                    max_fps: p.max_fps,
                    quality: p.quality,
                })
            }
            TYPE_AUTH_RESPONSE => {
                let p: AuthResponsePayload = serde_json::from_slice(body)?;
                Ok(DataPacket::AuthResponse {
                    accepted: p.accepted,
                    reason: p.reason,
                    host_name: p.host_name,
                    os: p.os,
                    displays: p.displays,
                    negotiated_codec: p.negotiated_codec,
                })
            }
            TYPE_VIDEO_FRAME => {
                if body.len() < VIDEO_FRAME_HEADER_LEN {
                    return Err(ProtocolError::PacketTooShort {
                        expected: 1 + VIDEO_FRAME_HEADER_LEN,
                        actual: bytes.len(),
                    });
                }
                let header = VideoFrameHeader {
                    codec: CodecId::try_from(body[0])?,
                    is_keyframe: body[1] != 0,
                    screen_width: u16::from_be_bytes([body[2], body[3]]),
                    screen_height: u16::from_be_bytes([body[4], body[5]]),
                    rect_x: u16::from_be_bytes([body[6], body[7]]),
                    rect_y: u16::from_be_bytes([body[8], body[9]]),
                    rect_w: u16::from_be_bytes([body[10], body[11]]),
                    rect_h: u16::from_be_bytes([body[12], body[13]]),
                    timestamp_us: u64::from_be_bytes(body[14..22].try_into().unwrap()),
                    frame_seq: u32::from_be_bytes(body[22..26].try_into().unwrap()),
                };
                Ok(DataPacket::VideoFrame {
                    header,
                    payload: body[VIDEO_FRAME_HEADER_LEN..].to_vec(),
                })
            }
            TYPE_INPUT => {
                let event: InputEvent = serde_json::from_slice(body)?;
                Ok(DataPacket::Input(event))
            }
            TYPE_PING => {
                if body.len() < 8 {
                    return Err(ProtocolError::PacketTooShort {
                        expected: 9,
                        actual: bytes.len(),
                    });
                }
                Ok(DataPacket::Ping {
                    client_timestamp_us: u64::from_be_bytes(body[0..8].try_into().unwrap()),
                })
            }
            TYPE_PONG => {
                if body.len() < 16 {
                    return Err(ProtocolError::PacketTooShort {
                        expected: 17,
                        actual: bytes.len(),
                    });
                }
                Ok(DataPacket::Pong {
                    client_timestamp_us: u64::from_be_bytes(body[0..8].try_into().unwrap()),
                    host_timestamp_us: u64::from_be_bytes(body[8..16].try_into().unwrap()),
                })
            }
            TYPE_STREAM_CONFIG => {
                let cfg: StreamConfig = serde_json::from_slice(body)?;
                Ok(DataPacket::StreamConfig(cfg))
            }
            TYPE_CLIPBOARD_SYNC => {
                let p: ClipboardPayload = serde_json::from_slice(body)?;
                Ok(DataPacket::ClipboardSync { text: p.text })
            }
            TYPE_DISCONNECT => {
                let p: DisconnectPayload = serde_json::from_slice(body)?;
                Ok(DataPacket::Disconnect { reason: p.reason })
            }
            other => Err(ProtocolError::UnknownPacketType(other)),
        }
    }
}

fn prepend_type(kind: u8, body: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(1 + body.len());
    out.push(kind);
    out.extend_from_slice(body);
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::input::MouseButton;

    #[test]
    fn relay_envelope_roundtrip() {
        let raw = wrap_relay_frame("session-abc-123", &[1, 2, 3, 4, 5]).unwrap();
        let (sid, payload) = unwrap_relay_frame(&raw).unwrap();
        assert_eq!(sid, "session-abc-123");
        assert_eq!(payload, &[1, 2, 3, 4, 5]);
    }

    #[test]
    fn all_data_packets_roundtrip() {
        let samples = vec![
            DataPacket::AuthRequest {
                password_proof: "deadbeef".into(),
                client_name: "viewer".into(),
                preferred_codecs: vec!["jpeg".into()],
                max_fps: 30,
                quality: 70,
            },
            DataPacket::AuthResponse {
                accepted: true,
                reason: "ok".into(),
                host_name: "devbox".into(),
                os: "linux".into(),
                displays: vec![DisplayInfo {
                    index: 0,
                    name: "Primary".into(),
                    width: 1920,
                    height: 1080,
                    is_primary: true,
                    scale_factor: 1.0,
                }],
                negotiated_codec: "jpeg".into(),
            },
            DataPacket::VideoFrame {
                header: VideoFrameHeader {
                    codec: CodecId::JpegFull,
                    is_keyframe: true,
                    screen_width: 1280,
                    screen_height: 720,
                    rect_x: 0,
                    rect_y: 0,
                    rect_w: 1280,
                    rect_h: 720,
                    timestamp_us: 1_234_567_890,
                    frame_seq: 42,
                },
                payload: vec![0xff, 0xd8, 0xff, 0xd9],
            },
            DataPacket::Input(InputEvent::MouseMove { x: 0.25, y: 0.75 }),
            DataPacket::Input(InputEvent::MouseButton {
                button: MouseButton::Left,
                down: true,
            }),
            DataPacket::Input(InputEvent::Shortcut {
                keys: vec!["Control".into(), "c".into()],
            }),
            DataPacket::Ping {
                client_timestamp_us: 99_999,
            },
            DataPacket::Pong {
                client_timestamp_us: 99_999,
                host_timestamp_us: 100_050,
            },
            DataPacket::StreamConfig(StreamConfig {
                quality: 80,
                max_fps: 60,
                display_index: 0,
                request_keyframe: true,
            }),
            DataPacket::ClipboardSync {
                text: "hello clipboard".into(),
            },
            DataPacket::Disconnect {
                reason: "user quit".into(),
            },
        ];

        for pkt in samples {
            let encoded = pkt.encode().unwrap();
            let decoded = DataPacket::decode(&encoded).unwrap();
            assert_eq!(decoded, pkt);
        }
    }
}
