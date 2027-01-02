//! The app itself: what is known, what is on the screen, and what a click does.

use veylit_core::island::{Event, Mode};
use veylit_core::motion::{Level, Tokens};
use veylit_core::view::{self, Action};
use veylit_core::world::{Peek, Tab, World};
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
    pub world: World,
    pub tab: Tab,
    /// What the island is saying while it peeks.
    pub saying: Option<Peek>,
    /// Stops a new song from being announced while nothing was playing before, and so on.
    pub quiet: bool,
}

impl App {
    pub fn new() -> Result<Self> {
        Ok(Self { gfx: Gfx::new()?, islands: vec![], tokens: Level::Standard.tokens(), world: World::default(), tab: Tab::Music, saying: None, quiet: false })
    }

    pub fn start(&mut self) -> Result<()> {
        let look = Look { blur: super::can_blur(), edge: false };
        if let Some(d) = Display::primary() {
            self.islands.push(IslandWindow::new(&self.gfx, 0, d, look)?);
        }
        self.refresh_all();
        Ok(())
    }

    pub fn refresh_all(&mut self) {
        for i in 0..self.islands.len() {
            self.refresh(i, false);
        }
    }

    /// Lays one island out again. `swap` cross-fades to it, for a different screen.
    pub fn refresh(&mut self, index: usize, swap: bool) {
        self.world.now = super::clock();
        let Some(i) = self.islands.get_mut(index) else { return };
        let scene = match (i.state.mode, &self.saying) {
            (Mode::Open, _) => view::open(&self.world, self.tab, &[], &i.pointer),
            (Mode::Peek, Some(what)) => view::peek(&self.world, what),
            _ => view::closed(&self.world, false),
        };
        i.show(&self.gfx, scene, swap, &self.tokens, self.world.now).or_log("show");
        let wait = self.world.next_change(i.state.mode == Mode::Open, self.tab);
        i.tick_in(wait);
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
            self.refresh(index, false);
        }
    }

    /// Shows a short message on every island that isn't open.
    pub fn say(&mut self, what: Peek, ms: u32) {
        let same = self.saying.as_ref().is_some_and(|s| std::mem::discriminant(s) == std::mem::discriminant(&what));
        self.saying = Some(what);
        for index in 0..self.islands.len() {
            let before = self.islands[index].state.mode;
            self.islands[index].event(Event::Peek(ms));
            self.refresh(index, before == Mode::Peek && !same);
        }
    }

    pub fn show_tab(&mut self, tab: Tab) {
        if self.tab != tab {
            self.tab = tab;
            for i in 0..self.islands.len() {
                let open = self.islands[i].state.mode == Mode::Open;
                self.refresh(i, open);
            }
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
            self.refresh(index, false);
        }
        if let Some((action, along)) = pressed {
            self.act(index, action, along);
        }
    }

    pub fn pointer_gone(&mut self, index: usize) {
        if let Some(i) = self.islands.get_mut(index) {
            i.pointer = Default::default();
            if i.state.mode == Mode::Open {
                self.refresh(index, false);
            }
        }
    }

    pub fn act(&mut self, _index: usize, action: Action, _along: f32) {
        let now = super::clock();
        match action {
            Action::Tab(tab) => return self.show_tab(tab),
            Action::TimerStart(seconds) => drop(self.world.timers.start("", seconds as f64, now)),
            Action::TimerToggle(id) => self.world.timers.toggle(id, now),
            Action::TimerAdd(id) => self.world.timers.add(id, 60.0, now),
            Action::TimerCancel(id) => self.world.timers.cancel(id),
            _ => {}
        }
        self.refresh_all();
    }
}
