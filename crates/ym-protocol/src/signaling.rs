use rand::Rng;
use serde::{Deserialize, Serialize};

pub const UDP_MAGIC: &[u8; 4] = b"YMP1";
pub const UDP_TYPE_PROBE: u8 = 0x01;
pub const UDP_TYPE_ACK: u8 = 0x02;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum SignalingMessage {
    HostRegister {
        device_id: String,
        host_name: String,
        os: String,
        public_key_b64: String,
        #[serde(default)]
        udp_endpoint: Option<String>,
    },
    HostRegistered {
        device_id: String,
        server_version: String,
        udp_port: u16,
    },
    ViewerConnect {
        target_device_id: String,
        viewer_name: String,
        public_key_b64: String,
        #[serde(default)]
        udp_endpoint: Option<String>,
    },
    SessionOffer {
        session_id: String,
        viewer_name: String,
        viewer_public_key_b64: String,
        #[serde(default)]
        viewer_udp_endpoint: Option<String>,
    },
    SessionPaired {
        session_id: String,
        host_device_id: String,
        host_name: String,
        host_os: String,
        host_public_key_b64: String,
        #[serde(default)]
        host_udp_endpoint: Option<String>,
    },
    SessionClosed {
        session_id: String,
        reason: String,
    },
    Heartbeat {
        timestamp_ms: u64,
    },
    HeartbeatAck {
        timestamp_ms: u64,
    },
    Error {
        code: String,
        message: String,
    },
}

pub fn normalize_device_id(raw: &str) -> String {
    raw.chars()
        .filter(|c| !c.is_whitespace() && *c != '-')
        .collect()
}

pub fn format_device_id(device_id: &str) -> String {
    let clean = normalize_device_id(device_id);
    if clean.len() == 9 && clean.chars().all(|c| c.is_ascii_digit()) {
        format!("{} {} {}", &clean[0..3], &clean[3..6], &clean[6..9])
    } else {
        clean
    }
}

pub fn generate_device_id() -> String {
    let mut rng = rand::thread_rng();
    rng.gen_range(100_000_000u32..=999_999_999u32).to_string()
}

pub fn generate_password(len: usize) -> String {
    const ALPHABET: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZ23456789abcdefghjkmnpqrstuvwxyz";
    let mut rng = rand::thread_rng();
    (0..len)
        .map(|_| {
            let idx = rng.gen_range(0..ALPHABET.len());
            ALPHABET[idx] as char
        })
        .collect()
}

pub fn encode_udp_probe() -> Vec<u8> {
    let mut buf = Vec::with_capacity(5);
    buf.extend_from_slice(UDP_MAGIC);
    buf.push(UDP_TYPE_PROBE);
    buf
}

pub fn is_udp_probe(bytes: &[u8]) -> bool {
    bytes.len() == 5 && &bytes[0..4] == UDP_MAGIC && bytes[4] == UDP_TYPE_PROBE
}

pub fn encode_udp_ack(addr: &str) -> Vec<u8> {
    let mut buf = Vec::with_capacity(5 + addr.len());
    buf.extend_from_slice(UDP_MAGIC);
    buf.push(UDP_TYPE_ACK);
    buf.extend_from_slice(addr.as_bytes());
    buf
}

pub fn decode_udp_ack(bytes: &[u8]) -> Option<String> {
    if bytes.len() <= 5 || &bytes[0..4] != UDP_MAGIC || bytes[4] != UDP_TYPE_ACK {
        return None;
    }
    std::str::from_utf8(&bytes[5..]).ok().map(str::to_owned)
}
