use std::sync::mpsc::{self, Sender};
use std::sync::Mutex;
use std::thread;

use anyhow::Context;
use tracing::debug;
use x11rb::connection::Connection;
use x11rb::protocol::xproto::{
    BUTTON_PRESS_EVENT, BUTTON_RELEASE_EVENT, KEY_PRESS_EVENT, KEY_RELEASE_EVENT,
    MOTION_NOTIFY_EVENT,
};
use x11rb::protocol::xtest::ConnectionExt as XtestExt;
use x11rb::rust_connection::RustConnection;
use ym_protocol::{InputEvent, MouseButton};

use super::InputInjector;

struct X11Command {
    event: InputEvent,
    screen_width: u16,
    screen_height: u16,
}

pub struct LinuxX11InputInjector {
    tx: Mutex<Sender<X11Command>>,
}

impl LinuxX11InputInjector {
    pub fn new() -> anyhow::Result<Self> {
        let (conn, screen_num) =
            x11rb::connect(None).context("failed to connect to X11 display for input injection")?;
        let root = conn.setup().roots[screen_num].root;
        let (tx, rx) = mpsc::channel::<X11Command>();

        thread::Builder::new()
            .name("ym-x11-input".into())
            .spawn(move || {
                let mut cur_x: i16 = 0;
                let mut cur_y: i16 = 0;
                while let Ok(cmd) = rx.recv() {
                    if let Err(err) = apply_x11(&conn, root, &mut cur_x, &mut cur_y, &cmd) {
                        debug!(error = %err, "x11 input injection error");
                    }
                }
            })
            .context("failed to spawn X11 input worker thread")?;

        Ok(Self { tx: Mutex::new(tx) })
    }
}

impl InputInjector for LinuxX11InputInjector {
    fn apply(
        &self,
        event: &InputEvent,
        screen_width: u16,
        screen_height: u16,
    ) -> anyhow::Result<()> {
        if let Ok(tx) = self.tx.lock() {
            let _ = tx.send(X11Command {
                event: event.clone(),
                screen_width,
                screen_height,
            });
        }
        Ok(())
    }
}

fn apply_x11(
    conn: &RustConnection,
    root: u32,
    cur_x: &mut i16,
    cur_y: &mut i16,
    cmd: &X11Command,
) -> anyhow::Result<()> {
    match &cmd.event {
        InputEvent::MouseMove { x, y } => {
            let rx = (x.clamp(0.0, 1.0) * cmd.screen_width.saturating_sub(1) as f32).round() as i16;
            let ry = (y.clamp(0.0, 1.0) * cmd.screen_height.saturating_sub(1) as f32).round() as i16;
            *cur_x = rx;
            *cur_y = ry;
            conn.xtest_fake_input(MOTION_NOTIFY_EVENT, 0, 0, root, rx, ry, 0)?;
            conn.flush()?;
        }
        InputEvent::MouseMoveRelative { dx, dy } => {
            let rx = (*cur_x as f32 + dx)
                .clamp(0.0, cmd.screen_width.saturating_sub(1) as f32)
                .round() as i16;
            let ry = (*cur_y as f32 + dy)
                .clamp(0.0, cmd.screen_height.saturating_sub(1) as f32)
                .round() as i16;
            *cur_x = rx;
            *cur_y = ry;
            conn.xtest_fake_input(MOTION_NOTIFY_EVENT, 0, 0, root, rx, ry, 0)?;
            conn.flush()?;
        }
        InputEvent::MouseButton { button, down } => {
            let detail = match button {
                MouseButton::Left => 1,
                MouseButton::Middle => 2,
                MouseButton::Right => 3,
            };
            let ev_type = if *down {
                BUTTON_PRESS_EVENT
            } else {
                BUTTON_RELEASE_EVENT
            };
            conn.xtest_fake_input(ev_type, detail, 0, root, 0, 0, 0)?;
            conn.flush()?;
        }
        InputEvent::MouseScroll { dx, dy } => {
            if dy.abs() > 0.0 {
                let btn = if *dy > 0.0 { 5 } else { 4 };
                let steps = dy.abs().ceil().min(10.0) as usize;
                for _ in 0..steps {
                    conn.xtest_fake_input(BUTTON_PRESS_EVENT, btn, 0, root, 0, 0, 0)?;
                    conn.xtest_fake_input(BUTTON_RELEASE_EVENT, btn, 0, root, 0, 0, 0)?;
                }
            }
            if dx.abs() > 0.0 {
                let btn = if *dx > 0.0 { 7 } else { 6 };
                let steps = dx.abs().ceil().min(10.0) as usize;
                for _ in 0..steps {
                    conn.xtest_fake_input(BUTTON_PRESS_EVENT, btn, 0, root, 0, 0, 0)?;
                    conn.xtest_fake_input(BUTTON_RELEASE_EVENT, btn, 0, root, 0, 0, 0)?;
                }
            }
            conn.flush()?;
        }
        InputEvent::Key { key, down } => {
            if let Some(keycode) = map_x11_keycode(key) {
                let ev_type = if *down {
                    KEY_PRESS_EVENT
                } else {
                    KEY_RELEASE_EVENT
                };
                conn.xtest_fake_input(ev_type, keycode, 0, root, 0, 0, 0)?;
                conn.flush()?;
            }
        }
        InputEvent::Shortcut { keys } => {
            let codes: Vec<u8> = keys.iter().filter_map(|k| map_x11_keycode(k)).collect();
            for &code in &codes {
                conn.xtest_fake_input(KEY_PRESS_EVENT, code, 0, root, 0, 0, 0)?;
            }
            for &code in codes.iter().rev() {
                conn.xtest_fake_input(KEY_RELEASE_EVENT, code, 0, root, 0, 0, 0)?;
            }
            conn.flush()?;
        }
        InputEvent::Text { .. } => {
            // Full Unicode/IME text injection on Linux is handled in Phase 2 (xdotool/libei).
        }
    }
    Ok(())
}

/// Standard X11 evdev keycodes (Linux xkb defaults).
fn map_x11_keycode(key: &str) -> Option<u8> {
    let code = match key {
        "Escape" => 9,
        "Backspace" => 22,
        "Tab" => 23,
        "Enter" | "Return" => 36,
        "Control" => 37,
        "Shift" => 50,
        "Alt" => 64,
        "Space" | " " => 65,
        "F1" => 67,
        "F2" => 68,
        "F3" => 69,
        "F4" => 70,
        "F5" => 71,
        "F6" => 72,
        "F7" => 73,
        "F8" => 74,
        "F9" => 75,
        "F10" => 76,
        "F11" => 95,
        "F12" => 96,
        "Home" => 110,
        "ArrowUp" => 111,
        "PageUp" => 112,
        "ArrowLeft" => 113,
        "ArrowRight" => 114,
        "End" => 115,
        "ArrowDown" => 116,
        "PageDown" => 117,
        "Delete" => 119,
        "Meta" => 133,
        k if k.len() == 1 => match k.chars().next()?.to_ascii_lowercase() {
            '1' => 10,
            '2' => 11,
            '3' => 12,
            '4' => 13,
            '5' => 14,
            '6' => 15,
            '7' => 16,
            '8' => 17,
            '9' => 18,
            '0' => 19,
            'q' => 24,
            'w' => 25,
            'e' => 26,
            'r' => 27,
            't' => 28,
            'y' => 29,
            'u' => 30,
            'i' => 31,
            'o' => 32,
            'p' => 33,
            'a' => 38,
            's' => 39,
            'd' => 40,
            'f' => 41,
            'g' => 42,
            'h' => 43,
            'j' => 44,
            'k' => 45,
            'l' => 46,
            'z' => 52,
            'x' => 53,
            'c' => 54,
            'v' => 55,
            'b' => 56,
            'n' => 57,
            'm' => 58,
            _ => return None,
        },
        _ => return None,
    };
    Some(code)
}
