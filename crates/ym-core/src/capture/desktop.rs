use anyhow::Context;
use xcap::Monitor;
use ym_protocol::DisplayInfo;

use super::{CapturedFrame, ScreenCapturer};

pub struct DesktopCapturer {
    monitor: Monitor,
    info: DisplayInfo,
}

impl DesktopCapturer {
    pub fn new() -> anyhow::Result<Self> {
        let mut monitors = Monitor::all().context("failed to enumerate monitors")?;
        if monitors.is_empty() {
            anyhow::bail!("no monitors found");
        }
        let index = monitors.iter().position(|m| m.is_primary()).unwrap_or(0);
        let monitor = monitors.swap_remove(index);

        let width = monitor.width().min(u16::MAX as u32) as u16;
        let height = monitor.height().min(u16::MAX as u32) as u16;
        let info = DisplayInfo {
            index: index as u32,
            name: monitor.name().to_owned(),
            width,
            height,
            is_primary: monitor.is_primary(),
            scale_factor: monitor.scale_factor(),
        };

        Ok(Self { monitor, info })
    }
}

impl ScreenCapturer for DesktopCapturer {
    fn display_info(&self) -> DisplayInfo {
        self.info.clone()
    }

    fn capture(&mut self) -> anyhow::Result<CapturedFrame> {
        let image = self
            .monitor
            .capture_image()
            .context("monitor capture_image failed")?;
        let width = image.width().min(u16::MAX as u32) as u16;
        let height = image.height().min(u16::MAX as u32) as u16;
        let rgba = image.as_raw();
        let pixel_count = width as usize * height as usize;
        let mut rgb = Vec::with_capacity(pixel_count * 3);

        for chunk in rgba.chunks_exact(4).take(pixel_count) {
            rgb.push(chunk[0]);
            rgb.push(chunk[1]);
            rgb.push(chunk[2]);
        }

        self.info.width = width;
        self.info.height = height;

        Ok(CapturedFrame { width, height, rgb })
    }
}
