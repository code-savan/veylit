//! Veylit's logic, with no Windows in it.
//!
//! Everything here runs and is tested on any machine: what the island shows, how it moves,
//! where each thing sits, the clipboard store, notes, timers. The `app` crate is the thin
//! layer that puts it on a real screen.

pub mod color;
pub mod island;
pub mod motion;
pub mod scene;
pub mod settings;
pub mod shade;
pub mod view;
pub mod world;
