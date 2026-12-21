use anyhow::Context;
use x11rb::connection::Connection;
use x11rb::protocol::xproto::{ConnectionExt, ImageFormat};
use x11rb::rust_connection::RustConnection;
use ym_protocol::DisplayInfo;

use super::{CapturedFrame, ScreenCapturer};

pub struct LinuxX11Capturer {
    conn: RustConnection,
    root: u32,
    width: u16,
    height: u16,
}

impl LinuxX11Capturer {
    pub fn new() -> anyhow::Result<Self> {
        let (conn, screen_num) =
            x11rb::connect(None).context("failed to connect to X11 display")?;
        let screen = &conn.setup().roots[screen_num];
        Ok(Self {
            root: screen.root,
            width: screen.width_in_pixels,
            height: screen.height_in_pixels,
            conn,
        })
    }
}

impl ScreenCapturer for LinuxX11Capturer {
    fn display_info(&self) -> DisplayInfo {
        DisplayInfo {
            index: 0,
            name: "X11 Root Display".into(),
            width: self.width,
            height: self.height,
            is_primary: true,
            scale_factor: 1.0,
        }
    }

    fn capture(&mut self) -> anyhow::Result<CapturedFrame> {
        let reply = self
            .conn
            .get_image(
                ImageFormat::Z_PIXMAP,
                self.root,
                0,
                0,
                self.width,
                self.height,
                !0,
            )?
            .reply()
            .context("x11 get_image failed")?;

        let data = &reply.data;
        let pixel_count = self.width as usize * self.height as usize;
        let mut rgb = vec![0u8; pixel_count * 3];

        // X11 Z_PIXMAP on standard 24/32-bit visuals is typically BGRX.
        if data.len() >= pixel_count * 4 {
            for i in 0..pixel_count {
                let s = i * 4;
                let d = i * 3;
                rgb[d] = data[s + 2];
                rgb[d + 1] = data[s + 1];
                rgb[d + 2] = data[s];
            }
        } else {
            anyhow::bail!(
                "unsupported X11 image layout: {} bytes for {}x{} (depth {})",
                data.len(),
                self.width,
                self.height,
                reply.depth
            );
        }

        Ok(CapturedFrame {
            width: self.width,
            height: self.height,
            rgb,
        })
    }
}
