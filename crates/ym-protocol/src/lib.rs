pub mod crypto;
pub mod error;
pub mod input;
pub mod media;
pub mod signaling;
pub mod wire;

pub use crypto::{
    compute_password_proof, decrypt_packet, derive_session_keys, encrypt_packet,
    verify_password_proof, KeyPair, SessionCipher, SessionKeys, HKDF_INFO, PROTOCOL_VERSION,
};
pub use error::ProtocolError;
pub use input::{InputEvent, MouseButton};
pub use media::{CodecId, DisplayInfo, StreamConfig, VideoFrameHeader};
pub use signaling::{
    decode_udp_ack, encode_udp_ack, encode_udp_probe, format_device_id, generate_device_id,
    generate_password, normalize_device_id, SignalingMessage, UDP_MAGIC,
};
pub use wire::{unwrap_relay_frame, wrap_relay_frame, DataPacket, VIDEO_FRAME_HEADER_LEN};
