use std::sync::{Arc, Mutex};

use ym_protocol::DisplayInfo;

use super::{CapturedFrame, ScreenCapturer};

#[derive(Debug, Clone, Copy)]
pub struct VirtualCursorState {
    pub x: f32,
    pub y: f32,
    pub left_down: bool,
    pub right_down: bool,
    pub clicks: u64,
}

impl Default for VirtualCursorState {
    fn default() -> Self {
        Self {
            x: 0.5,
            y: 0.5,
            left_down: false,
            right_down: false,
            clicks: 0,
        }
    }
}

pub struct SyntheticCapturer {
    width: u16,
    height: u16,
    frame_idx: u64,
    cursor_state: Arc<Mutex<VirtualCursorState>>,
}

impl SyntheticCapturer {
    pub fn new(
        width: u16,
        height: u16,
        cursor_state: Option<Arc<Mutex<VirtualCursorState>>>,
    ) -> Self {
        Self {
            width: width.max(64),
            height: height.max(64),
            frame_idx: 0,
            cursor_state: cursor_state.unwrap_or_default(),
        }
    }
}

impl ScreenCapturer for SyntheticCapturer {
    fn display_info(&self) -> DisplayInfo {
        DisplayInfo {
            index: 0,
            name: "Virtual Display (ym-control demo)".into(),
            width: self.width,
            height: self.height,
            is_primary: true,
            scale_factor: 1.0,
        }
    }

    fn capture(&mut self) -> anyhow::Result<CapturedFrame> {
        let w = self.width as usize;
        let h = self.height as usize;
        let t = self.frame_idx;
        self.frame_idx = self.frame_idx.wrapping_add(1);

        let cursor = *self.cursor_state.lock().unwrap_or_else(|e| e.into_inner());
        let cx = ((cursor.x.clamp(0.0, 1.0)) * (w.saturating_sub(1)) as f32) as isize;
        let cy = ((cursor.y.clamp(0.0, 1.0)) * (h.saturating_sub(1)) as f32) as isize;

        let sweep_x = ((t * 5) % w as u64) as isize;
        let ball_x = (((t * 4) % ((w.saturating_sub(40)) as u64 * 2)) as isize - (w as isize - 40)).abs() + 20;
        let ball_y = (((t * 3) % ((h.saturating_sub(40)) as u64 * 2)) as isize - (h as isize - 40)).abs() + 20;

        let mut rgb = vec![0u8; w * h * 3];

        for y in 0..h {
            let yi = y as isize;
            let row_offset = y * w * 3;
            let is_h_grid = y % 40 == 0;
            let bg_b = 34u8.saturating_add(((y * 28) / h.max(1)) as u8);

            for x in 0..w {
                let xi = x as isize;
                let idx = row_offset + x * 3;

                // Subtle dark slate grid
                let mut r = 18u8;
                let mut g = 24u8;
                let mut b = bg_b;

                if is_h_grid || x % 40 == 0 {
                    r = 32;
                    g = 42;
                    b = 58;
                }

                // Moving horizontal top progress bar
                if y < 10 {
                    let bar_end = ((t * 8) % w as u64) as usize;
                    if x < bar_end {
                        r = 56;
                        g = 189;
                        b = 248;
                    } else {
                        r = 28;
                        g = 36;
                        b = 50;
                    }
                }

                // Vertical sweep accent line
                if (xi - sweep_x).abs() <= 1 {
                    r = 34;
                    g = 211;
                    b = 238;
                }

                // Moving circle marker so frame motion is immediately obvious
                let dx = xi - ball_x;
                let dy = yi - ball_y;
                if dx * dx + dy * dy <= 18 * 18 {
                    r = 99;
                    g = 102;
                    b = 241;
                }

                // Interactive remote cursor crosshair
                let cdx = xi - cx;
                let cdy = yi - cy;
                let cross_len = 14isize;
                if (cdx.abs() <= cross_len && cdy.abs() <= 1)
                    || (cdy.abs() <= cross_len && cdx.abs() <= 1)
                {
                    if cursor.left_down {
                        r = 244;
                        g = 63;
                        b = 94;
                    } else if cursor.right_down {
                        r = 250;
                        g = 204;
                        b = 21;
                    } else {
                        r = 74;
                        g = 222;
                        b = 128;
                    }
                }

                rgb[idx] = r;
                rgb[idx + 1] = g;
                rgb[idx + 2] = b;
            }
        }

        Ok(CapturedFrame {
            width: self.width,
            height: self.height,
            rgb,
        })
    }
}
