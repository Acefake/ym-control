use anyhow::Context;
use jpeg_encoder::{ColorType, Encoder};
use ym_protocol::{CodecId, VideoFrameHeader};
use zune_jpeg::JpegDecoder;

use crate::capture::CapturedFrame;

use super::{DecodedFrame, EncodedFrame, VideoDecoder, VideoEncoder};

#[derive(Default)]
pub struct JpegVideoEncoder {
    last_hash: Option<u64>,
    frames_since_keyframe: u32,
}

impl JpegVideoEncoder {
    pub fn new() -> Self {
        Self::default()
    }

    fn sampled_hash(frame: &CapturedFrame) -> u64 {
        // Fast sampled FNV-1a hash across the RGB buffer for low-overhead static-screen detection.
        let mut hash: u64 = 0xcbf29ce484222325;
        let bytes = &frame.rgb;
        hash ^= frame.width as u64;
        hash = hash.wrapping_mul(0x100000001b3);
        hash ^= frame.height as u64;
        hash = hash.wrapping_mul(0x100000001b3);

        let stride = (bytes.len() / 4096).max(1);
        let mut idx = 0;
        while idx < bytes.len() {
            hash ^= bytes[idx] as u64;
            hash = hash.wrapping_mul(0x100000001b3);
            idx += stride;
        }
        hash
    }
}

impl VideoEncoder for JpegVideoEncoder {
    fn codec_id(&self) -> CodecId {
        CodecId::JpegFull
    }

    fn encode(
        &mut self,
        frame: &CapturedFrame,
        quality: u8,
        force_keyframe: bool,
    ) -> anyhow::Result<Option<EncodedFrame>> {
        let hash = Self::sampled_hash(frame);
        let heartbeat_keyframe = self.frames_since_keyframe >= 60;

        if !force_keyframe && !heartbeat_keyframe && self.last_hash == Some(hash) {
            self.frames_since_keyframe = self.frames_since_keyframe.saturating_add(1);
            return Ok(None);
        }

        let clamped_quality = quality.clamp(10, 100);
        let mut buf = Vec::with_capacity((frame.width as usize * frame.height as usize) / 4);
        let encoder = Encoder::new(&mut buf, clamped_quality);
        encoder
            .encode(&frame.rgb, frame.width, frame.height, ColorType::Rgb)
            .context("jpeg encode failed")?;

        self.last_hash = Some(hash);
        self.frames_since_keyframe = 0;

        Ok(Some(EncodedFrame {
            codec: CodecId::JpegFull,
            is_keyframe: true,
            width: frame.width,
            height: frame.height,
            data: buf,
        }))
    }
}

#[derive(Default)]
pub struct JpegVideoDecoder;

impl JpegVideoDecoder {
    pub fn new() -> Self {
        Self
    }
}

impl VideoDecoder for JpegVideoDecoder {
    fn decode(&mut self, _header: &VideoFrameHeader, data: &[u8]) -> anyhow::Result<DecodedFrame> {
        let mut decoder = JpegDecoder::new(data);
        let rgb = decoder.decode().context("jpeg decode failed")?;
        let info = decoder
            .info()
            .context("missing decoded jpeg dimensions")?;

        Ok(DecodedFrame {
            width: info.width,
            height: info.height,
            rgb,
        })
    }
}
