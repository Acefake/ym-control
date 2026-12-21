pub mod jpeg;

use ym_protocol::{CodecId, VideoFrameHeader};

use crate::capture::CapturedFrame;

pub use jpeg::{JpegVideoDecoder, JpegVideoEncoder};

#[derive(Debug, Clone)]
pub struct EncodedFrame {
    pub codec: CodecId,
    pub is_keyframe: bool,
    pub width: u16,
    pub height: u16,
    pub data: Vec<u8>,
}

#[derive(Debug, Clone)]
pub struct DecodedFrame {
    pub width: u16,
    pub height: u16,
    /// Tightly packed RGB888 bytes (`width * height * 3`).
    pub rgb: Vec<u8>,
}

pub trait VideoEncoder: Send {
    fn codec_id(&self) -> CodecId;
    fn encode(
        &mut self,
        frame: &CapturedFrame,
        quality: u8,
        force_keyframe: bool,
    ) -> anyhow::Result<Option<EncodedFrame>>;
}

pub trait VideoDecoder: Send {
    fn decode(&mut self, header: &VideoFrameHeader, data: &[u8]) -> anyhow::Result<DecodedFrame>;
}
