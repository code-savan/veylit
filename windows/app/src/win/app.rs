//! The app itself: what is known, what is on the screen, and what a click does.

use veylit_core::island::{Event, Mode};
use veylit_core::motion::{Level, Tokens};
use veylit_core::view::{self, Action};
use windows::core::Result;

use super::gfx::Gfx;
use super::island::IslandWindow;
use super::paths::OrLog;
use super::stage::Look;
use super::window::Display;

pub struct App {
    pub gfx: Gfx,
    pub islands: Vec<IslandWindow>,
    pub tokens: Tokens,
}

impl App {
    pub fn new() -> Result<Self> {
        Ok(Self { gfx: Gfx::new()?, islands: vec![], tokens: Level::Standard.tokens() })
    }

    pub fn start(&mut self) -> Result<()> {
        let look = Look { blur: super::can_blur(), edge: false };
        if let Some(d) = Display::primary() {
            self.islands.push(IslandWindow::new(&self.gfx, 0, d, look)?);
        }
        self.refresh(0);
        Ok(())
    }

    /// Lays one island out again.
    pub fn refresh(&mut self, index: usize) {
        let Some(i) = self.islands.get_mut(index) else { return };
        let scene = match i.state.mode {
            Mode::Closed | Mode::Peek => view::closed(),
            Mode::Open => view::open(&i.pointer),
        };
        i.show(&self.gfx, scene, &self.tokens, super::clock()).or_log("show");
    }

    pub fn island(&mut self, index: usize, event: Event) {
        let Some(i) = self.islands.get_mut(index) else { return };
        let changed = i.event(event);
        if i.state.mode == Mode::Closed {
            match event {
                Event::Enter => drop(i.stage.swell(self.tokens.hover_scale, &self.tokens)),
                Event::Leave => drop(i.stage.swell(1.0, &self.tokens)),
                _ => {}
            }
        }
        if changed {
            let _ = self.islands[index].stage.swell(1.0, &self.tokens);
            self.refresh(index);
        }
    }

    pub fn pointer(&mut self, index: usize, x: i32, y: i32, down: Option<bool>) {
        let Some(i) = self.islands.get_mut(index) else { return };
        let at = i.to_scene(x, y);
        let under = |p: Option<(f32, f32)>| p.and_then(|(x, y)| i.scene().hits.iter().rposition(|h| h.rect.contains(x, y)));
        let moved = under(i.pointer.at) != under(Some(at));
        i.pointer.at = Some(at);
        if let Some(d) = down {
            i.pointer.down = d;
        }
        if i.state.mode != Mode::Open {
            if down == Some(true) {
                self.island(index, Event::Click);
            }
            return;
        }
        let pressed = (down == Some(false)).then(|| i.scene().hit_at(at.0, at.1).map(|(h, along)| (h.action.clone(), along))).flatten();
        if moved || down.is_some() {
            self.refresh(index);
        }
        if let Some((action, along)) = pressed {
            self.act(index, action, along);
        }
    }

    pub fn pointer_gone(&mut self, index: usize) {
        if let Some(i) = self.islands.get_mut(index) {
            i.pointer = Default::default();
            if i.state.mode == Mode::Open {
                self.refresh(index);
            }
        }
    }

    pub fn act(&mut self, _index: usize, action: Action, _along: f32) {
        match action {
            Action::Nothing => {}
        }
    }
}
