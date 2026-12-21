use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MouseButton {
    Left,
    Right,
    Middle,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum InputEvent {
    MouseMove { x: f32, y: f32 },
    MouseMoveRelative { dx: f32, dy: f32 },
    MouseButton { button: MouseButton, down: bool },
    MouseScroll { dx: f32, dy: f32 },
    Key { key: String, down: bool },
    Text { text: String },
    Shortcut { keys: Vec<String> },
}
