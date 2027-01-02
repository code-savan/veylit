//! The app itself: what is known, what is on the screen, and what a click does.

use veylit_core::island::{Event, Mode};
use veylit_core::motion::Tokens;
use veylit_core::scene::{ImageKey, Rect};
use veylit_core::settings::{Displays, Hotkey, Settings, Style};
use veylit_core::view::{self, Action, glyph};
use veylit_core::world::{Audio, Battery, Device, Media, Peek, Tab, World};
use windows::Win32::Foundation::HWND;
use windows::Win32::UI::WindowsAndMessaging::{MB_ICONASTERISK, PostMessageW, PostQuitMessage};
use windows::core::Result;

use super::audio::{self, Sound};
use super::devices::Nearby;
use super::gfx::Gfx;
use super::island::IslandWindow;
use super::media::{self, Players};
use super::paths::{OrLog, log};
use super::power::{self, BatteryWatch, Brightness};
use super::stage::Look;
use super::system::{self, Command, Edge, Tray};
use super::window::Display;

/// How long each kind of message stays.
const LEVEL_MS: u32 = 1400;
const NEWS_MS: u32 = 2600;
const ALARM_MS: u32 = 8000;

/// The parts that listen to Windows. Each one sleeps until something happens, and stops when dropped.
struct Ears {
    tray: Tray,
    _edge: Edge,
    players: Players,
    sound: Sound,
    brightness: Brightness,
    _battery: BatteryWatch,
    nearby: Option<Nearby>,
}

/// A slider being dragged.
struct Drag {
    index: usize,
    action: Action,
    line: Rect,
}

pub struct App {
    pub gfx: Gfx,
    pub islands: Vec<IslandWindow>,
    pub tokens: Tokens,
    pub settings: Settings,
    pub world: World,
    pub tab: Tab,
    /// What the island is saying while it peeks.
    pub saying: Option<Peek>,
    /// Shows made-up things for pictures, so what is really going on must not get in.
    pub demo: bool,
    /// Shortcuts another app already had.
    pub taken: Vec<Hotkey>,
    blur: bool,
    hub: HWND,
    ears: Option<Ears>,
    drag: Option<Drag>,
}

impl App {
    pub fn new(hub: HWND) -> Result<Self> {
        let settings = system::load_settings();
        Ok(Self {
            gfx: Gfx::new()?,
            islands: vec![],
            tokens: settings.motion.respecting(system::allows_motion()).tokens(),
            settings,
            world: World::default(),
            tab: Tab::Music,
            saying: None,
            demo: false,
            taken: vec![],
            blur: super::can_blur(),
            hub,
            ears: None,
            drag: None,
        })
    }

    /// Puts an island on each display that should have one.
    pub fn build_islands(&mut self) {
        self.islands.clear();
        self.drag = None;
        let edge = self.settings.style == Style::Edge;
        let look = Look { blur: self.blur && !edge, edge };
        for d in self.wanted_displays() {
            if let Some(mut i) = IslandWindow::new(&self.gfx, self.islands.len(), d, look).or_log("island") {
                i.state.open_on_click = self.settings.open_on_click;
                self.islands.push(i);
            }
        }
        self.refresh_all();
        self.look_for_full_screen();
    }

    fn wanted_displays(&self) -> Vec<Display> {
        match self.settings.displays {
            Displays::Primary => Display::primary().into_iter().collect(),
            Displays::All => Display::all(),
        }
    }

    /// Starts everything that listens. Comes after the queue is ready, so no news is lost.
    pub fn listen(&mut self) {
        let primary = Display::primary().map_or(0, |d| d.handle);
        self.ears = Some(Ears {
            tray: Tray::new(self.hub),
            _edge: Edge::new(self.hub),
            players: Players::start(),
            sound: Sound::start(),
            brightness: Brightness::start(primary),
            _battery: BatteryWatch::new(self.hub),
            nearby: None,
        });
        self.follow_devices();
        self.take_keys();
        self.battery_changed();
        self.look_for_full_screen();
    }

    /// Leaves the made-up things behind and shows what is really going on.
    pub fn get_real(&mut self) {
        (self.demo, self.world, self.saying) = (false, World::default(), None);
        self.ears = None;
        self.listen();
        self.refresh_all();
    }

    fn follow_devices(&mut self) {
        let want = self.settings.show_devices;
        if let Some(e) = &mut self.ears {
            if !want {
                e.nearby = None;
                self.world.devices.clear();
            } else if e.nearby.is_none() {
                e.nearby = Nearby::start().or_log("bluetooth");
            }
        }
    }

    fn take_keys(&mut self) {
        self.taken = system::take_keys(self.hub, &self.settings);
        if let Some(k) = self.taken.first() {
            self.say(Peek::Say { glyph: glyph::SETTINGS, text: format!("Another app uses {k}") }, NEWS_MS);
        }
    }

    /// Explorer restarted, and its taskbar forgot us.
    pub fn taskbar_came_back(&mut self) {
        if let Some(e) = &self.ears {
            e.tray.add();
        }
        self.islands.iter().for_each(IslandWindow::raise);
    }

    /// Displays, scale or see-through effects may have changed. Starts again only if they did.
    pub fn check_surroundings(&mut self) {
        self.tokens = self.settings.motion.respecting(system::allows_motion()).tokens();
        let blur = super::can_blur();
        let now = self.wanted_displays();
        let same = blur == self.blur && now.len() == self.islands.len() && self.islands.iter().zip(&now).all(|(i, d)| i.display == *d);
        if !same {
            self.blur = blur;
            self.build_islands();
        }
    }

    pub fn look_for_full_screen(&mut self) {
        let filled = if self.settings.hide_in_full_screen { system::filled_display(&Display::all()) } else { None };
        for i in &mut self.islands {
            i.hide(Some(i.display.handle) == filled);
        }
    }

    /// The user went to another window, so an island opened by keyboard has done its job.
    pub fn went_elsewhere(&mut self) {
        self.look_for_full_screen();
        for index in 0..self.islands.len() {
            self.island(index, Event::Dismiss);
        }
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
        let mode = i.state.mode;
        let scene = match (mode, &self.saying) {
            (Mode::Open, _) => view::open(&self.world, self.tab, &[], &i.pointer),
            (Mode::Peek, Some(what)) => view::peek(&self.world, what),
            _ => view::closed(&self.world, self.settings.tuck),
        };
        i.show(&self.gfx, scene, swap, &self.tokens, self.world.now).or_log("show");
        let music = match mode {
            Mode::Open => self.tab == Tab::Music,
            Mode::Peek => self.saying == Some(Peek::Track),
            Mode::Closed => false,
        };
        let colors = self.world.media().filter(|m| music && m.playing).and_then(|m| m.colors);
        i.glow(&self.gfx, colors).or_log("glow");
        i.tick_in(self.world.next_change(mode == Mode::Open, self.tab));
    }

    /// The one clock of an island went off: a digit to change, or a timer that ended.
    pub fn time_passed(&mut self, index: usize) {
        for t in self.world.timers.finished(super::clock()) {
            unsafe {
                let _ = windows::Win32::System::Diagnostics::Debug::MessageBeep(MB_ICONASTERISK);
            }
            self.say(Peek::TimerDone(t.label), ALARM_MS);
        }
        self.refresh(index, false);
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
            let _ = i.stage.swell(1.0, &self.tokens);
            self.refresh(index, false);
        }
    }

    /// Opens or closes the island on the display the pointer is on.
    pub fn toggle(&mut self) {
        let here = Display::with_pointer().map(|d| d.handle);
        let index = self.islands.iter().position(|i| Some(i.display.handle) == here).unwrap_or(0);
        self.island(index, Event::Toggle);
    }

    /// Keeps islands open underneath a menu.
    pub fn hold(&mut self, yes: bool) {
        for index in 0..self.islands.len() {
            self.island(index, Event::Hold(yes));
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
        if let Some(d) = self.drag.as_ref().filter(|d| d.index == index) {
            let along = ((at.0 - d.line.x) / d.line.w).clamp(0.0, 1.0);
            let action = d.action.clone();
            let done = down == Some(false);
            if done {
                self.drag = None;
                i.pointer.down = false;
            }
            return self.slide(action, along, done);
        }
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
        let hit = i.scene().hit_at(at.0, at.1).map(|(h, along)| (h.clone(), along));
        if moved || down.is_some() {
            self.refresh(index, false);
        }
        match (hit, down) {
            (Some((h, along)), Some(true)) if h.slider => {
                self.drag = Some(Drag { index, action: h.action.clone(), line: h.rect });
                self.slide(h.action, along, false);
            }
            (Some((h, _)), Some(false)) if !h.slider => self.act(h.action),
            _ => {}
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

    /// A slider moved. Sound and light follow along; a song only jumps when you let go.
    fn slide(&mut self, action: Action, along: f32, done: bool) {
        let now = super::clock();
        match action {
            Action::Volume => {
                if let Some(a) = &mut self.world.audio {
                    (a.volume, a.muted) = (along, false);
                }
                self.ask_sound(audio::Ask::Set(along));
            }
            Action::Brightness => {
                self.world.brightness = Some(along);
                if let Some(e) = self.ears.as_ref().filter(|_| !self.demo) {
                    e.brightness.set(along);
                }
            }
            Action::Seek => {
                let Some(id) = self.world.media().map(|m| m.id.clone()) else { return };
                let Some(m) = self.world.media.iter_mut().find(|m| m.id == id) else { return };
                (m.position, m.at) = (along as f64 * m.length, now);
                if done {
                    let to = m.position;
                    self.ask_player(media::Ask::Seek(id, to));
                }
            }
            _ => return,
        }
        self.refresh_all();
    }

    fn ask_sound(&self, what: audio::Ask) {
        if let Some(e) = self.ears.as_ref().filter(|_| !self.demo) {
            e.sound.ask(what);
        }
    }

    fn ask_player(&self, what: media::Ask) {
        if let Some(e) = self.ears.as_ref().filter(|_| !self.demo) {
            e.players.ask(what);
        }
    }

    pub fn act(&mut self, action: Action) {
        let now = super::clock();
        let player = self.world.media().map(|m| m.id.clone());
        match action {
            Action::Tab(tab) => return self.show_tab(tab),
            Action::Menu => unsafe {
                let _ = PostMessageW(Some(self.hub), system::WM_MENU, Default::default(), Default::default());
            },
            Action::Clipboard => self.command(Command::Clipboard),
            Action::Notes => self.command(Command::Notes),
            Action::PlayPause => {
                if let Some(id) = player {
                    // Shown at once; the player's own report follows a moment later.
                    if let Some(m) = self.world.media.iter_mut().find(|m| m.id == id) {
                        (m.position, m.at) = (m.elapsed(now), now);
                        m.playing = !m.playing;
                    }
                    self.ask_player(media::Ask::PlayPause(id));
                }
            }
            Action::Next => drop(player.map(|id| self.ask_player(media::Ask::Next(id)))),
            Action::Previous => drop(player.map(|id| self.ask_player(media::Ask::Previous(id)))),
            Action::Source(n) => self.world.picked = self.world.media.get(n).map(|m| m.id.clone()),
            Action::OpenPlayer => {
                if let Some(id) = player.filter(|_| !self.demo) {
                    super::shell::bring_up(&id);
                }
            }
            Action::Mute => {
                if let Some(a) = &mut self.world.audio {
                    a.muted = !a.muted;
                }
                self.ask_sound(audio::Ask::Mute);
            }
            Action::Output(n) => {
                if let Some(a) = &mut self.world.audio
                    && let Some(id) = a.outputs.get(n).map(|o| o.id.clone())
                {
                    a.current = id.clone();
                    self.ask_sound(audio::Ask::Use(id));
                }
            }
            Action::TimerStart(seconds) => drop(self.world.timers.start("", seconds as f64, now)),
            Action::TimerToggle(id) => self.world.timers.toggle(id, now),
            Action::TimerAdd(id) => self.world.timers.add(id, 60.0, now),
            Action::TimerCancel(id) => self.world.timers.cancel(id),
            // Sliders are handled as they move, and the rest belongs to parts that aren't here.
            _ => return,
        }
        self.refresh_all();
    }

    /// Something chosen from the menu, or a shortcut.
    pub fn command(&mut self, c: Command) {
        let s = &mut self.settings;
        match c {
            Command::Island => return self.toggle(),
            Command::Clipboard | Command::Notes | Command::Settings => return,
            Command::StartAtLogin => {
                system::start_at_login(!system::starts_at_login()).or_log("start at login");
                return;
            }
            Command::Quit => return unsafe { PostQuitMessage(0) },
            Command::Motion(level) => s.motion = level,
            Command::Displays(d) => s.displays = d,
            Command::Style(style) => s.style = style,
            Command::OpenOnClick => s.open_on_click = !s.open_on_click,
            Command::HideInFullScreen => s.hide_in_full_screen = !s.hide_in_full_screen,
            Command::Tuck => s.tuck = !s.tuck,
        }
        self.settings_changed();
        if matches!(c, Command::Style(_) | Command::Displays(_)) {
            self.build_islands();
        }
    }

    /// Saves the choices and makes them real.
    pub fn settings_changed(&mut self) {
        if !self.demo {
            system::save_settings(&self.settings);
        }
        self.tokens = self.settings.motion.respecting(system::allows_motion()).tokens();
        for i in &mut self.islands {
            i.state.open_on_click = self.settings.open_on_click;
        }
        self.follow_devices();
        self.look_for_full_screen();
        self.refresh_all();
    }

    pub fn media_changed(&mut self, list: Vec<Media>) {
        if self.demo {
            return;
        }
        let song = |w: &World| w.media().filter(|m| m.playing && !m.title.is_empty()).map(|m| (m.id.clone(), m.title.clone(), m.artist.clone()));
        let (before, first) = (song(&self.world), self.world.media.is_empty());
        if self.world.media == list {
            return;
        }
        self.world.media = list;
        if self.world.picked.as_ref().is_some_and(|p| !self.world.media.iter().any(|m| &m.id == p)) {
            self.world.picked = None;
        }
        let covers: Vec<u64> = self.world.media.iter().filter_map(|m| m.cover).collect();
        self.gfx.keep_images(|k| !matches!(k, ImageKey::Cover(c) if !covers.contains(c)));
        let after = song(&self.world);
        // Music that was already on when Veylit started is not news.
        let started = first && super::clock() < 5.0;
        if after.is_some() && after != before && self.settings.show_track && !started {
            self.say(Peek::Track, NEWS_MS);
        }
        self.refresh_all();
    }

    pub fn audio_changed(&mut self, now: Option<Audio>, loud: bool) {
        if self.demo || (self.world.audio == now && !loud) {
            return;
        }
        // Our own slider is ahead of what Windows reports back.
        if self.drag.as_ref().is_some_and(|d| d.action == Action::Volume) {
            return;
        }
        let known = self.world.audio.is_some();
        self.world.audio = now;
        if loud && known && self.settings.show_volume {
            self.say(Peek::Volume, LEVEL_MS);
        }
        self.refresh_all();
    }

    pub fn brightness_changed(&mut self, now: f32, loud: bool) {
        if self.demo || self.drag.as_ref().is_some_and(|d| d.action == Action::Brightness) {
            return;
        }
        let before = self.world.brightness.replace(now);
        // Our own change comes back as news too; it says nothing new.
        let moved = before.is_some_and(|b| (b - now).abs() > 0.015);
        if loud && moved && self.settings.show_volume {
            self.say(Peek::Brightness, LEVEL_MS);
        }
        self.refresh_all();
    }

    pub fn battery_changed(&mut self) {
        if self.demo {
            return;
        }
        let now: Option<Battery> = power::battery();
        let before = std::mem::replace(&mut self.world.battery, now);
        if before == now {
            return;
        }
        if let (Some(b), Some(n)) = (before, now)
            && n.is_news(&b)
            && self.settings.show_battery
        {
            self.say(Peek::Battery, NEWS_MS);
        }
        self.refresh_all();
    }

    pub fn device_here(&mut self, d: Device, news: bool) {
        if self.demo {
            return;
        }
        match self.world.devices.iter_mut().find(|o| o.id == d.id) {
            Some(old) => *old = d.clone(),
            None => self.world.devices.push(d.clone()),
        }
        if news && self.settings.show_devices {
            self.say(Peek::Device(d), NEWS_MS);
        }
        self.refresh_all();
    }

    pub fn device_gone(&mut self, id: &str) {
        if !self.demo {
            self.world.devices.retain(|d| d.id != id);
            self.refresh_all();
        }
    }
}

impl Drop for App {
    fn drop(&mut self) {
        log("closed");
    }
}
