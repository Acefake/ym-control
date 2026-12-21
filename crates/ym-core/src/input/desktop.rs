use std::sync::mpsc::{self, Sender};
use std::sync::Mutex;
use std::thread;

use anyhow::Context;
use enigo::{Axis, Button, Coordinate, Direction, Enigo, Key, Keyboard, Mouse, Settings};
use tracing::debug;
use ym_protocol::{InputEvent, MouseButton};

use super::InputInjector;

struct InputCommand {
    event: InputEvent,
    screen_width: u16,
    screen_height: u16,
}

/// Dedicated-thread wrapper around `enigo::Enigo` so input injection is safely `Send + Sync`
/// on Windows and macOS.
pub struct DesktopInputInjector {
    tx: Mutex<Sender<InputCommand>>,
}

impl DesktopInputInjector {
    pub fn new() -> anyhow::Result<Self> {
        let (init_tx, init_rx) = mpsc::channel::<anyhow::Result<()>>();
        let (tx, rx) = mpsc::channel::<InputCommand>();

        thread::Builder::new()
            .name("ym-enigo-input".into())
            .spawn(move || {
                let mut enigo = match Enigo::new(&Settings::default()) {
                    Ok(e) => {
                        let _ = init_tx.send(Ok(()));
                        e
                    }
                    Err(err) => {
                        let _ = init_tx.send(Err(anyhow::anyhow!("enigo init failed: {err}")));
                        return;
                    }
                };

                while let Ok(cmd) = rx.recv() {
                    if let Err(err) = apply_enigo(&mut enigo, &cmd) {
                        debug!(error = %err, "enigo input injection error");
                    }
                }
            })
            .context("failed to spawn desktop input worker thread")?;

        init_rx
            .recv()
            .context("desktop input thread exited during init")??;

        Ok(Self { tx: Mutex::new(tx) })
    }
}

impl InputInjector for DesktopInputInjector {
    fn apply(
        &self,
        event: &InputEvent,
        screen_width: u16,
        screen_height: u16,
    ) -> anyhow::Result<()> {
        if let Ok(tx) = self.tx.lock() {
            let _ = tx.send(InputCommand {
                event: event.clone(),
                screen_width,
                screen_height,
            });
        }
        Ok(())
    }
}

fn apply_enigo(enigo: &mut Enigo, cmd: &InputCommand) -> anyhow::Result<()> {
    match &cmd.event {
        InputEvent::MouseMove { x, y } => {
            let px = (x.clamp(0.0, 1.0) * cmd.screen_width.saturating_sub(1) as f32).round() as i32;
            let py =
                (y.clamp(0.0, 1.0) * cmd.screen_height.saturating_sub(1) as f32).round() as i32;
            enigo.move_mouse(px, py, Coordinate::Abs)?;
        }
        InputEvent::MouseMoveRelative { dx, dy } => {
            enigo.move_mouse(dx.round() as i32, dy.round() as i32, Coordinate::Rel)?;
        }
        InputEvent::MouseButton { button, down } => {
            let btn = match button {
                MouseButton::Left => Button::Left,
                MouseButton::Right => Button::Right,
                MouseButton::Middle => Button::Middle,
            };
            let dir = if *down {
                Direction::Press
            } else {
                Direction::Release
            };
            enigo.button(btn, dir)?;
        }
        InputEvent::MouseScroll { dx, dy } => {
            if dy.abs() > 0.0 {
                enigo.scroll(dy.round() as i32, Axis::Vertical)?;
            }
            if dx.abs() > 0.0 {
                enigo.scroll(dx.round() as i32, Axis::Horizontal)?;
            }
        }
        InputEvent::Key { key, down } => {
            if let Some(k) = map_key(key) {
                let dir = if *down {
                    Direction::Press
                } else {
                    Direction::Release
                };
                enigo.key(k, dir)?;
            }
        }
        InputEvent::Text { text } => {
            enigo.text(text)?;
        }
        InputEvent::Shortcut { keys } => {
            let mapped: Vec<Key> = keys.iter().filter_map(|k| map_key(k)).collect();
            for &k in &mapped {
                enigo.key(k, Direction::Press)?;
            }
            for &k in mapped.iter().rev() {
                enigo.key(k, Direction::Release)?;
            }
        }
    }
    Ok(())
}

fn map_key(name: &str) -> Option<Key> {
    let key = match name {
        "Enter" | "Return" => Key::Return,
        "Backspace" => Key::Backspace,
        "Tab" => Key::Tab,
        "Escape" => Key::Escape,
        "Control" => Key::Control,
        "Alt" => Key::Alt,
        "Shift" => Key::Shift,
        "Meta" => Key::Meta,
        "ArrowUp" => Key::UpArrow,
        "ArrowDown" => Key::DownArrow,
        "ArrowLeft" => Key::LeftArrow,
        "ArrowRight" => Key::RightArrow,
        "Space" | " " => Key::Space,
        "Delete" => Key::Delete,
        "Home" => Key::Home,
        "End" => Key::End,
        "PageUp" => Key::PageUp,
        "PageDown" => Key::PageDown,
        "F1" => Key::F1,
        "F2" => Key::F2,
        "F3" => Key::F3,
        "F4" => Key::F4,
        "F5" => Key::F5,
        "F6" => Key::F6,
        "F7" => Key::F7,
        "F8" => Key::F8,
        "F9" => Key::F9,
        "F10" => Key::F10,
        "F11" => Key::F11,
        "F12" => Key::F12,
        other => {
            let mut chars = other.chars();
            let ch = chars.next()?;
            if chars.next().is_some() {
                return None;
            }
            Key::Unicode(ch)
        }
    };
    Some(key)
}
