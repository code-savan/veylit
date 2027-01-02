//! What the island shows in each state.

use crate::color::{Color, ink};
use crate::scene::{Align, Pointer, Scene, Type, rect};

#[derive(Clone, Debug, PartialEq)]
pub enum Action {
    Nothing,
}

pub const OPEN_WIDTH: f32 = 500.0;
pub const OPEN_RADIUS: f32 = 32.0;

pub fn closed() -> Scene<Action> {
    let mut s = Scene::new(104.0, 28.0);
    s.fill(rect(36.0, 12.5, 32.0, 3.0), 1.5, Color::white(0.34));
    s
}

pub fn open(p: &Pointer) -> Scene<Action> {
    let mut s = Scene::new(OPEN_WIDTH, 176.0);
    s.put(rect(0.0, 60.0, OPEN_WIDTH, 22.0), "Nothing playing", Type::Title, true, Align::Center, 1, ink::PRIMARY);
    s.put(rect(0.0, 86.0, OPEN_WIDTH, 18.0), "Play something and it shows up here", Type::Body, false, Align::Center, 1, ink::SECONDARY);
    s.chip(210.0, 116.0, "Open Spotify", false, p, Action::Nothing);
    s
}
