use std::sync::{Arc, Mutex};

use ym_protocol::{InputEvent, MouseButton};

use crate::capture::VirtualCursorState;

use super::InputInjector;

/// Updates an optional virtual cursor state for headless/demo sessions without touching OS input.
pub struct NoopInputInjector {
    cursor_state: Option<Arc<Mutex<VirtualCursorState>>>,
}

impl NoopInputInjector {
    pub fn new(cursor_state: Option<Arc<Mutex<VirtualCursorState>>>) -> Self {
        Self { cursor_state }
    }
}

impl InputInjector for NoopInputInjector {
    fn apply(
        &self,
        event: &InputEvent,
        screen_width: u16,
        screen_height: u16,
    ) -> anyhow::Result<()> {
        if let Some(state_arc) = &self.cursor_state {
            let mut state = state_arc.lock().unwrap_or_else(|e| e.into_inner());
            apply_to_virtual_cursor(&mut state, event, screen_width, screen_height);
        }
        Ok(())
    }
}

/// Records all incoming input events for integration testing while updating virtual cursor state.
#[derive(Default)]
pub struct RecordingInputInjector {
    events: Arc<Mutex<Vec<InputEvent>>>,
    cursor_state: Option<Arc<Mutex<VirtualCursorState>>>,
}

impl RecordingInputInjector {
    pub fn new(cursor_state: Option<Arc<Mutex<VirtualCursorState>>>) -> Self {
        Self {
            events: Arc::new(Mutex::new(Vec::new())),
            cursor_state,
        }
    }

    pub fn recorded(&self) -> Vec<InputEvent> {
        self.events
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }
}

impl InputInjector for RecordingInputInjector {
    fn apply(
        &self,
        event: &InputEvent,
        screen_width: u16,
        screen_height: u16,
    ) -> anyhow::Result<()> {
        self.events
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .push(event.clone());
        if let Some(state_arc) = &self.cursor_state {
            let mut state = state_arc.lock().unwrap_or_else(|e| e.into_inner());
            apply_to_virtual_cursor(&mut state, event, screen_width, screen_height);
        }
        Ok(())
    }
}

fn apply_to_virtual_cursor(
    state: &mut VirtualCursorState,
    event: &InputEvent,
    screen_width: u16,
    screen_height: u16,
) {
    match event {
        InputEvent::MouseMove { x, y } => {
            state.x = x.clamp(0.0, 1.0);
            state.y = y.clamp(0.0, 1.0);
        }
        InputEvent::MouseMoveRelative { dx, dy } => {
            let w = screen_width.max(1) as f32;
            let h = screen_height.max(1) as f32;
            state.x = (state.x + dx / w).clamp(0.0, 1.0);
            state.y = (state.y + dy / h).clamp(0.0, 1.0);
        }
        InputEvent::MouseButton { button, down } => match button {
            MouseButton::Left => {
                state.left_down = *down;
                if *down {
                    state.clicks = state.clicks.saturating_add(1);
                }
            }
            MouseButton::Right => {
                state.right_down = *down;
                if *down {
                    state.clicks = state.clicks.saturating_add(1);
                }
            }
            MouseButton::Middle => {}
        },
        _ => {}
    }
}
