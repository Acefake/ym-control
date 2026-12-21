use thiserror::Error;

#[derive(Debug, Error)]
pub enum ProtocolError {
    #[error("invalid protocol version: expected {expected}, got {actual}")]
    InvalidVersion { expected: u8, actual: u8 },

    #[error("packet too short: need at least {expected} bytes, got {actual}")]
    PacketTooShort { expected: usize, actual: usize },

    #[error("invalid key length: expected 32 bytes, got {0}")]
    InvalidKeyLength(usize),

    #[error("base64 decode error: {0}")]
    Base64(#[from] base64::DecodeError),

    #[error("json serialization error: {0}")]
    Json(#[from] serde_json::Error),

    #[error("utf-8 decode error: {0}")]
    Utf8(#[from] std::str::Utf8Error),

    #[error("hkdf expansion failed")]
    HkdfExpand,

    #[error("aead encryption failed")]
    EncryptFailed,

    #[error("aead decryption failed")]
    DecryptFailed,

    #[error("replayed or out-of-order packet counter: {0}")]
    ReplayDetected(u64),

    #[error("unknown packet type: 0x{0:02x}")]
    UnknownPacketType(u8),

    #[error("unknown codec id: {0}")]
    UnknownCodec(u8),

    #[error("session id too long for relay envelope: {0} bytes")]
    SessionIdTooLong(usize),
}
