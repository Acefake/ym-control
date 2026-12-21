use std::sync::{Arc, Mutex};

use tracing::warn;
use ym_protocol::DisplayInfo;

pub mod synthetic;

#[cfg(target_os = "linux")]
pub mod linux_x11;

#[cfg(any(target_os = "windows", target_os = "macos"))]
pub mod desktop;

pub use synthetic::{SyntheticCapturer, VirtualCursorState};

#[derive(Debug, Clone)]
pub struct CapturedFrame {
    pub width: u16,
    pub height: u16,
    /// Tightly packed RGB888 bytes (`width * height * 3`).
    pub rgb: Vec<u8>,
}

pub trait ScreenCapturer: Send {
    fn display_info(&self) -> DisplayInfo;
    fn capture(&mut self) -> anyhow::Result<CapturedFrame>;
}

pub fn create_default_capturer(
    prefer_virtual: bool,
    width: u16,
    height: u16,
    cursor_state: Option<Arc<Mutex<VirtualCursorState>>>,
) -> (Box<dyn ScreenCapturer>, bool) {
    if prefer_virtual {
        return (
            Box::new(SyntheticCapturer::new(width, height, cursor_state)),
            true,
        );
    }

    #[cfg(target_os = "linux")]
    {
        match linux_x11::LinuxX11Capturer::new() {
            Ok(cap) => return (Box::new(cap), false),
            Err(err) => {
                warn!(error = %err, "Linux X11 capture unavailable; falling back to virtual display");
            }
        }
    }

    #[cfg(any(target_os = "windows", target_os = "macos"))]
    {
        match desktop::DesktopCapturer::new() {
            Ok(cap) => return (Box::new(cap), false),
            Err(err) => {
                warn!(error = %err, "Desktop capture unavailable; falling back to virtual display");
            }
        }
    }

    (
        Box::new(SyntheticCapturer::new(width, height, cursor_state)),
        true,
    )
}
