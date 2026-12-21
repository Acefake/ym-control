use serde::{Deserialize, Serialize};

use crate::error::ProtocolError;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[repr(u8)]
pub enum CodecId {
    JpegFull = 1,
    JpegTile = 2,
    H264 = 3,
    Hevc = 4,
    Av1 = 5,
}

impl CodecId {
    pub fn as_str(self) -> &'static str {
        match self {
            CodecId::JpegFull => "jpeg",
            CodecId::JpegTile => "jpeg_tile",
            CodecId::H264 => "h264",
            CodecId::Hevc => "hevc",
            CodecId::Av1 => "av1",
        }
    }
}

impl TryFrom<u8> for CodecId {
    type Error = ProtocolError;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            1 => Ok(CodecId::JpegFull),
            2 => Ok(CodecId::JpegTile),
            3 => Ok(CodecId::H264),
            4 => Ok(CodecId::Hevc),
            5 => Ok(CodecId::Av1),
            other => Err(ProtocolError::UnknownCodec(other)),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DisplayInfo {
    pub index: u32,
    pub name: String,
    pub width: u16,
    pub height: u16,
    pub is_primary: bool,
    pub scale_factor: f32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoFrameHeader {
    pub codec: CodecId,
    pub is_keyframe: bool,
    pub screen_width: u16,
    pub screen_height: u16,
    pub rect_x: u16,
    pub rect_y: u16,
    pub rect_w: u16,
    pub rect_h: u16,
    pub timestamp_us: u64,
    pub frame_seq: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct StreamConfig {
    pub quality: u8,
    pub max_fps: u8,
    pub display_index: u32,
    #[serde(default)]
    pub request_keyframe: bool,
}
