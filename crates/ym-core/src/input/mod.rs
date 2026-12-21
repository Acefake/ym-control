use std::sync::{Arc, Mutex};

use tracing::warn;
use ym_protocol::InputEvent;

use crate::capture::VirtualCursorState;

pub mod noop;

#[cfg(target_os = "linux")]
pub mod linux_x11;

#[cfg(any(target_os = "windows", target_os = "macos"))]
pub mod desktop;

pub use noop::{NoopInputInjector, RecordingInputInjector};

pub trait InputInjector: Send + Sync {
    fn apply(&self, event: &InputEvent, screen_width: u16, screen_height: u16)
        -> anyhow::Result<()>;
}

pub fn create_default_injector(
    prefer_virtual: bool,
    cursor_state: Option<Arc<Mutex<VirtualCursorState>>>,
) -> Arc<dyn InputInjector> {
    if prefer_virtual {
        return Arc::new(NoopInputInjector::new(cursor_state));
    }

    #[cfg(target_os = "linux")]
    {
        match linux_x11::LinuxX11InputInjector::new() {
            Ok(inj) => return Arc::new(inj),
            Err(err) => {
                warn!(error = %err, "Linux X11 input injector unavailable; falling back to virtual cursor injector");
            }
        }
    }

    #[cfg(any(target_os = "windows", target_os = "macos"))]
    {
        match desktop::DesktopInputInjector::new() {
            Ok(inj) => return Arc::new(inj),
            Err(err) => {
                warn!(error = %err, "Desktop input injector unavailable; falling back to virtual cursor injector");
            }
        }
    }

    Arc::new(NoopInputInjector::new(cursor_state))
}
