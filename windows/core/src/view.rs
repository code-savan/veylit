//! Every face of the island, laid out as plain data.

use crate::color::{Color, ink};
use crate::scene::{Align, ImageKey, Item, Live, Pointer, Rect, Scene, Type, chip_width, rect, width};
use crate::world::{Battery, Device, Media, Peek, Tab, World, clock_text, left_short, left_text};

#[derive(Clone, Debug, PartialEq)]
pub enum Action {
    Tab(Tab),
    Clipboard,
    Notes,
    Menu,
    PlayPause,
    Next,
    Previous,
    Seek,
    Source(usize),
    OpenPlayer,
    Volume,
    Mute,
    Brightness,
    Output(usize),
    TimerStart(u32),
    TimerToggle(u32),
    TimerAdd(u32),
    TimerCancel(u32),
    ShelfItem(usize),
    ShelfRemove(usize),
    ShelfClear,
    ShelfScroll(i32),
    /// Belongs to the private add-on.
    Pro(u32),
}

pub type Island = Scene<Action>;

pub const OPEN_WIDTH: f32 = 500.0;
pub const OPEN_RADIUS: f32 = 32.0;
pub const PEEK_RADIUS: f32 = 26.0;
const PAD: f32 = 20.0;
const TOP: f32 = 54.0;
/// How many files the shelf shows at once.
pub const SHELF_ROOM: usize = 6;

pub mod glyph {
    pub const MUSIC: char = '\u{E8D6}';
    pub const PLAY: char = '\u{F5B0}';
    pub const PAUSE: char = '\u{F8AE}';
    pub const NEXT: char = '\u{F8AD}';
    pub const PREVIOUS: char = '\u{F8AC}';
    pub const TIMER: char = '\u{E916}';
    pub const SHELF: char = '\u{E7B8}';
    pub const DEVICES: char = '\u{E9E9}';
    pub const CLIPBOARD: char = '\u{E77F}';
    pub const NOTES: char = '\u{E70B}';
    pub const MORE: char = '\u{E712}';
    pub const MUTE: char = '\u{E74F}';
    pub const SUN: char = '\u{E706}';
    pub const BOLT: char = '\u{E945}';
    pub const CLOSE: char = '\u{E711}';
    pub const CHECK: char = '\u{E73E}';
    pub const LEFT: char = '\u{E76B}';
    pub const RIGHT: char = '\u{E76C}';
    pub const SPEAKER: char = '\u{E7F5}';
    pub const SEARCH: char = '\u{E721}';
    pub const PIN: char = '\u{E718}';
    pub const PINNED: char = '\u{E840}';
    pub const DELETE: char = '\u{E74D}';
    pub const LINK: char = '\u{E71B}';
    pub const FILE: char = '\u{E8A5}';
    pub const PICTURE: char = '\u{E8B9}';
    pub const ADD: char = '\u{E710}';
    pub const LOCK: char = '\u{E72E}';
    pub const SETTINGS: char = '\u{E713}';
    pub const EDIT: char = '\u{E70F}';
}

pub fn volume_glyph(volume: f32, muted: bool) -> char {
    match volume {
        _ if muted => glyph::MUTE,
        v if v < 0.005 => '\u{E992}',
        v if v < 0.34 => '\u{E993}',
        v if v < 0.67 => '\u{E994}',
        _ => '\u{E995}',
    }
}

fn percent(v: f32) -> String {
    format!("{}%", (v.clamp(0.0, 1.0) * 100.0).round() as i32)
}

/// A cover, or a quiet square with a note when there is none.
fn cover(s: &mut Island, r: Rect, radius: f32, m: &Media) {
    match m.cover {
        Some(id) => s.image(r, radius, ImageKey::Cover(id)),
        None => {
            s.items.push(Item::Gradient { rect: r, radius, from: Color::white(0.2), to: Color::white(0.08) });
            s.icon(r, glyph::MUSIC, r.w * 0.38, ink::SECONDARY);
        }
    }
    s.stroke(r.inset(0.5), radius, 1.0, Color::white(0.1));
}

pub fn accent(m: Option<&Media>) -> Color {
    m.and_then(|m| m.colors).map_or(Color::white(0.9), |c| c[0].mix(Color::white(1.0), 0.35))
}

/// Resting at the top of the screen. `tuck` leaves only a sliver when there is nothing to say.
pub fn closed(w: &World, tuck: bool) -> Island {
    let media = w.media().filter(|m| m.playing);
    let timer = w.timers.soonest();
    if media.is_none() && timer.is_none() {
        if tuck {
            let mut s = Scene::new(96.0, 6.0);
            s.fill(rect(0.0, 0.0, 96.0, 6.0), 3.0, Color::white(0.12));
            return s;
        }
        let mut s = Scene::new(104.0, 28.0);
        s.fill(rect(36.0, 12.5, 32.0, 3.0), 1.5, Color::white(0.34));
        return s;
    }
    let words = timer.map(|t| left_short(t.left(w.now)));
    let side = words.as_ref().map_or(0.0, |t| width(t, Type::Small, true).ceil() + 30.0);
    let title = media.map(|m| (m, width(&m.title, Type::Small, true).ceil().clamp(24.0, 150.0)));
    let music = title.map_or(0.0, |(_, tw)| 22.0 + 8.0 + tw + 10.0 + 18.0);
    let gap = if media.is_some() && timer.is_some() { 14.0 } else { 0.0 };
    let mut s = Scene::new((music + side + gap + 20.0).max(104.0), 34.0);
    let mut x = 6.0 + (s.w - music - side - gap - 20.0) / 2.0;
    if let Some((m, tw)) = title {
        cover(&mut s, rect(x, 6.0, 22.0, 22.0), 6.0, m);
        s.bold(rect(x + 30.0, 0.0, tw, 34.0), m.title.clone(), Type::Small, ink::PRIMARY);
        s.live.push(Live::Wave { rect: rect(x + 40.0 + tw, 11.0, 18.0, 12.0), color: accent(media), playing: true });
        x += music + gap;
    } else {
        x += 4.0;
    }
    if let (Some(t), Some(words)) = (timer, words) {
        let color = if t.paused.is_some() { ink::TERTIARY } else { ink::ALARM };
        s.items.push(Item::Ring { rect: rect(x, 9.0, 16.0, 16.0), width: 2.5, progress: t.part(w.now), color, track: Color::white(0.16) });
        s.bold(rect(x + 24.0, 0.0, side - 22.0, 34.0), words, Type::Small, ink::PRIMARY);
    }
    s
}

fn level(glyph: char, value: f32, quiet: bool) -> Island {
    let mut s = Scene::new(268.0, 44.0);
    s.icon(rect(14.0, 10.0, 24.0, 24.0), glyph, 16.0, if quiet { ink::TERTIARY } else { ink::PRIMARY });
    s.bar(rect(50.0, 19.0, 152.0, 6.0), if quiet { 0.0 } else { value }, Color::white(0.95));
    let words = if quiet { "Muted".into() } else { percent(value) };
    s.put(rect(206.0, 0.0, 46.0, 44.0), words, Type::Small, true, Align::End, 1, ink::SECONDARY);
    s
}

/// An icon in a circle, a line, and a quieter line.
fn notice(glyph: char, tint: Color, title: &str, more: &str) -> Island {
    let words = width(title, Type::Body, true).max(width(more, Type::Small, false)).ceil().clamp(80.0, 260.0);
    let mut s = Scene::new(words + 84.0, 60.0);
    s.fill(rect(12.0, 12.0, 36.0, 36.0), 18.0, tint.alpha(0.2));
    s.icon(rect(12.0, 12.0, 36.0, 36.0), glyph, 17.0, tint);
    if more.is_empty() {
        s.bold(rect(60.0, 0.0, words + 8.0, 60.0), title, Type::Body, ink::PRIMARY);
    } else {
        s.bold(rect(60.0, 12.0, words + 8.0, 18.0), title, Type::Body, ink::PRIMARY);
        s.text(rect(60.0, 31.0, words + 8.0, 16.0), more, Type::Small, ink::SECONDARY);
    }
    s
}

fn battery_words(b: &Battery) -> (String, String) {
    let title = match (b.charging, b.plugged) {
        (true, _) => "Charging",
        (_, true) => "Plugged in",
        _ if b.percent <= 20 => "Battery is low",
        _ => "On battery",
    };
    let more = match b.minutes {
        Some(m) if !b.plugged && m >= 60 => format!("{}%, about {} h {} min left", b.percent, m / 60, m % 60),
        Some(m) if !b.plugged => format!("{}%, about {m} min left", b.percent),
        _ => format!("{}%", b.percent),
    };
    (title.into(), more)
}

fn battery_color(percent: u8, charging: bool) -> Color {
    match percent {
        _ if charging => ink::FOCUS,
        0..=10 => ink::DANGER,
        11..=20 => ink::ALARM,
        _ => Color::white(0.95),
    }
}

pub fn peek(w: &World, what: &Peek) -> Island {
    match what {
        Peek::Volume => {
            let a = w.audio.clone().unwrap_or_default();
            level(volume_glyph(a.volume, a.muted), a.volume, a.muted)
        }
        Peek::Brightness => level(glyph::SUN, w.brightness.unwrap_or(0.0), false),
        Peek::Track => {
            let Some(m) = w.media() else { return closed(w, false) };
            let words = width(&m.title, Type::Body, true).max(width(&m.artist, Type::Small, false)).ceil().clamp(90.0, 230.0);
            let mut s = Scene::new(words + 112.0, 60.0);
            cover(&mut s, rect(10.0, 10.0, 40.0, 40.0), 12.0, m);
            s.bold(rect(62.0, 12.0, words, 18.0), m.title.clone(), Type::Body, ink::PRIMARY);
            s.text(rect(62.0, 31.0, words, 16.0), m.artist.clone(), Type::Small, ink::SECONDARY);
            s.live.push(Live::Wave { rect: rect(s.w - 38.0, 23.0, 20.0, 14.0), color: accent(Some(m)), playing: m.playing });
            s
        }
        Peek::Battery => {
            let b = w.battery.unwrap_or_default();
            let (title, more) = battery_words(&b);
            notice(glyph::BOLT, battery_color(b.percent, b.plugged), &title, &more)
        }
        Peek::Device(d) => {
            let more = d.battery.map_or("Connected".to_string(), |b| format!("Connected, {b}%"));
            notice(d.kind.glyph(), ink::FOCUS, &d.name, &more)
        }
        Peek::TimerDone(label) => notice(glyph::TIMER, ink::ALARM, if label.is_empty() { "Time's up" } else { label }, if label.is_empty() { "" } else { "Time's up" }),
        Peek::Say { glyph, text } => notice(*glyph, ink::FOCUS, text, ""),
    }
}

/// A tab the add-on brings: its number, icon and name.
#[derive(Clone, Debug, PartialEq)]
pub struct ExtraTab {
    pub id: u8,
    pub glyph: char,
    pub name: String,
}

/// The row of icons along the top of an open island.
pub fn header(s: &mut Island, tab: Tab, extra: &[ExtraTab], p: &Pointer) {
    let mut x = 14.0;
    let own = [
        (Tab::Music, glyph::MUSIC, "Now playing"),
        (Tab::Timers, glyph::TIMER, "Timers"),
        (Tab::Shelf, glyph::SHELF, "Shelf"),
        (Tab::Devices, glyph::DEVICES, "Sound, light and devices"),
    ];
    let extras = extra.iter().map(|e| (Tab::Pro(e.id), e.glyph, e.name.as_str()));
    for (t, g, name) in own.into_iter().chain(extras) {
        let r = rect(x, 10.0, 38.0, 30.0);
        let on = t == tab;
        s.fill(r, 15.0, if on { ink::SELECTED } else { p.fill(r, Color::white(0.0)) });
        s.icon(r, g, 15.0, if on { ink::PRIMARY } else { ink::SECONDARY });
        s.hit(r, Action::Tab(t), name);
        x += 42.0;
    }
    let mut x = s.w - 14.0 - 34.0;
    for (g, name, action) in [
        (glyph::MORE, "More", Action::Menu),
        (glyph::NOTES, "New note", Action::Notes),
        (glyph::CLIPBOARD, "Clipboard", Action::Clipboard),
    ] {
        s.icon_button(rect(x, 10.0, 34.0, 30.0), g, 15.0, ink::SECONDARY, p, action, name);
        x -= 37.0;
    }
}

pub fn open(w: &World, tab: Tab, extra: &[ExtraTab], p: &Pointer) -> Island {
    let mut s = match tab {
        Tab::Music => music(w, p),
        Tab::Timers => timers(w, p),
        Tab::Shelf => shelf(w, p),
        Tab::Devices => devices(w, p),
        Tab::Pro(_) => Scene::new(OPEN_WIDTH, 200.0),
    };
    header(&mut s, tab, extra, p);
    s
}

fn empty(s: &mut Island, glyph: char, title: &str, more: &str) {
    let mid = TOP + (s.h - TOP - PAD) / 2.0;
    s.icon(rect(0.0, mid - 44.0, s.w, 32.0), glyph, 24.0, ink::TERTIARY);
    s.put(rect(0.0, mid - 6.0, s.w, 20.0), title, Type::Body, true, Align::Center, 1, ink::PRIMARY);
    s.put(rect(0.0, mid + 14.0, s.w, 18.0), more, Type::Small, false, Align::Center, 1, ink::SECONDARY);
}

fn volume_slider(s: &mut Island, w: &World, r: Rect, p: &Pointer) {
    let Some(a) = &w.audio else { return };
    let icon = rect(r.x, r.y + (r.h - 30.0) / 2.0, 30.0, 30.0);
    s.icon_button(icon, volume_glyph(a.volume, a.muted), 15.0, ink::SECONDARY, p, Action::Mute, if a.muted { "Unmute" } else { "Mute" });
    let line = rect(r.x + 36.0, r.y, r.w - 36.0, r.h);
    let thick = if p.over(line) { 6.0 } else { 4.0 };
    s.bar(line.center(line.w, thick), if a.muted { 0.0 } else { a.volume }, Color::white(0.9));
    s.slider(line, Action::Volume, "Volume");
}

fn music(w: &World, p: &Pointer) -> Island {
    let Some(m) = w.media() else {
        let mut s = Scene::new(OPEN_WIDTH, 184.0);
        empty(&mut s, glyph::MUSIC, "Nothing playing", "Play something in any app and it shows up here");
        return s;
    };
    let mut s = Scene::new(OPEN_WIDTH, 208.0);
    let art = rect(PAD, TOP, 108.0, 108.0);
    cover(&mut s, art, 18.0, m);
    s.hit(art, Action::OpenPlayer, format!("Open {}", m.app));
    if let Some(icon) = &m.icon {
        s.image(rect(art.right() - 22.0, art.bottom() - 22.0, 28.0, 28.0), 7.0, icon.clone());
    }

    let x = art.right() + 20.0;
    let right = OPEN_WIDTH - PAD;
    // Every app that has something playing or paused, so you can pick.
    let mut edge = right;
    if w.media.len() > 1 {
        for (i, other) in w.media.iter().enumerate().take(4).rev() {
            let r = rect(edge - 30.0, TOP, 30.0, 30.0);
            let on = other.id == m.id;
            s.fill(r, 10.0, if on { ink::SELECTED } else { p.fill(r, Color::white(0.0)) });
            match &other.icon {
                Some(icon) => s.items.push(Item::Image { rect: r.center(18.0, 18.0), radius: 4.0, image: icon.clone(), fade: if on { 1.0 } else { 0.6 } }),
                None => s.icon(r, glyph::MUSIC, 13.0, ink::SECONDARY),
            }
            s.hit(r, Action::Source(i), other.app.clone());
            edge -= 33.0;
        }
        edge -= 8.0;
    }
    s.bold(rect(x, TOP + 2.0, edge - x, 22.0), m.title.clone(), Type::Title, ink::PRIMARY);
    let artist = if m.artist.is_empty() { m.app.clone() } else { m.artist.clone() };
    s.text(rect(x, TOP + 26.0, edge - x, 18.0), artist, Type::Body, ink::SECONDARY);

    let y = TOP + 64.0;
    let faint = |yes: bool| if yes { ink::PRIMARY } else { ink::QUATERNARY };
    s.icon_button(rect(x - 8.0, y + 3.0, 38.0, 38.0), glyph::PREVIOUS, 17.0, faint(m.can_previous), p, Action::Previous, "Previous");
    let play = rect(x + 36.0, y, 44.0, 44.0);
    s.fill(play, 22.0, if p.over(play) { Color::white(1.0) } else { Color::white(0.92) });
    s.icon(play, if m.playing { glyph::PAUSE } else { glyph::PLAY }, 18.0, Color::black(0.88));
    s.hit(play, Action::PlayPause, if m.playing { "Pause" } else { "Play" });
    s.icon_button(rect(x + 86.0, y + 3.0, 38.0, 38.0), glyph::NEXT, 17.0, faint(m.can_next), p, Action::Next, "Next");
    volume_slider(&mut s, w, rect(right - 148.0, y + 5.0, 148.0, 34.0), p);

    let y = art.bottom() + 20.0;
    if m.length > 0.0 {
        let at = m.elapsed(w.now);
        s.text(rect(PAD, y, 48.0, 15.0), clock_text(at), Type::Caption, ink::TERTIARY);
        s.put(rect(right - 48.0, y, 48.0, 15.0), format!("-{}", clock_text(m.length - at)), Type::Caption, false, Align::End, 1, ink::TERTIARY);
        let line = rect(PAD + 50.0, y, right - PAD - 100.0, 15.0);
        let thick = if m.can_seek && p.over(line) { 5.0 } else { 3.0 };
        let rate = if m.rate > 0.0 { m.rate } else { 1.0 };
        let from = (at / m.length) as f32;
        let seconds = if m.playing { ((m.length - at) / rate) as f32 } else { 0.0 };
        s.live.push(Live::Progress { rect: line.center(line.w, thick), color: accent(Some(m)), track: Color::white(0.16), from, seconds });
        if m.can_seek {
            s.slider(line, Action::Seek, "Position");
        }
    } else {
        s.put(rect(PAD, y, right - PAD, 15.0), m.app.clone(), Type::Caption, false, Align::Start, 1, ink::TERTIARY);
    }
    s
}

pub const PRESETS: [(u32, &str); 6] = [(60, "1 min"), (300, "5 min"), (600, "10 min"), (1500, "25 min"), (2700, "45 min"), (3600, "1 hour")];

fn timers(w: &World, p: &Pointer) -> Island {
    let Some(t) = w.timers.soonest() else {
        let mut s = Scene::new(OPEN_WIDTH, 168.0);
        s.put(rect(0.0, TOP + 8.0, s.w, 22.0), "Start a timer", Type::Title, true, Align::Center, 1, ink::PRIMARY);
        presets(&mut s, TOP + 54.0, p);
        return s;
    };
    let others: Vec<_> = w.timers.list.iter().filter(|o| o.id != t.id).take(3).collect();
    let mut s = Scene::new(OPEN_WIDTH, 224.0);
    let ring = rect(PAD + 4.0, TOP + 2.0, 104.0, 104.0);
    let color = if t.paused.is_some() { ink::TERTIARY } else { ink::ALARM };
    s.items.push(Item::Ring { rect: ring, width: 8.0, progress: t.part(w.now), color, track: Color::white(0.1) });
    s.icon(ring, glyph::TIMER, 26.0, color);
    let x = ring.right() + 24.0;
    let room = if others.is_empty() { OPEN_WIDTH - PAD - x } else { 184.0 };
    s.bold(rect(x, TOP, room, 44.0), left_text(t.left(w.now)), Type::Display, ink::PRIMARY);
    let label = if t.label.is_empty() { format!("{} timer", left_short(t.total)) } else { t.label.clone() };
    s.text(rect(x, TOP + 44.0, room, 18.0), if t.paused.is_some() { "Paused".into() } else { label }, Type::Body, ink::SECONDARY);
    let mut cx = x;
    for (text, strong, action) in [
        (if t.paused.is_some() { "Resume" } else { "Pause" }, true, Action::TimerToggle(t.id)),
        ("+1 min", false, Action::TimerAdd(t.id)),
        ("Stop", false, Action::TimerCancel(t.id)),
    ] {
        cx = s.chip(cx, TOP + 76.0, text, strong, p, action).right() + 6.0;
    }
    for (i, o) in others.iter().enumerate() {
        let r = rect(OPEN_WIDTH - PAD - 132.0, TOP + i as f32 * 36.0, 132.0, 32.0);
        s.fill(r, 16.0, ink::WELL);
        s.items.push(Item::Ring { rect: rect(r.x + 9.0, r.y + 8.0, 16.0, 16.0), width: 2.5, progress: o.part(w.now), color: ink::ALARM, track: Color::white(0.16) });
        s.bold(rect(r.x + 34.0, r.y, 64.0, 32.0), left_text(o.left(w.now)), Type::Small, ink::PRIMARY);
        s.icon_button(rect(r.right() - 29.0, r.y + 3.0, 26.0, 26.0), glyph::CLOSE, 10.0, ink::TERTIARY, p, Action::TimerCancel(o.id), "Stop this timer");
    }
    presets(&mut s, 224.0 - PAD - 26.0, p);
    s
}

fn presets(s: &mut Island, y: f32, p: &Pointer) {
    let total: f32 = PRESETS.iter().map(|(_, t)| chip_width(t)).sum::<f32>() + 8.0 * (PRESETS.len() - 1) as f32;
    let mut x = ((s.w - total) / 2.0).round();
    for (seconds, text) in PRESETS {
        x = s.chip(x, y, text, false, p, Action::TimerStart(seconds)).right() + 8.0;
    }
}

fn shelf(w: &World, p: &Pointer) -> Island {
    let mut s = Scene::new(OPEN_WIDTH, 184.0);
    let well = rect(PAD - 4.0, TOP - 2.0, OPEN_WIDTH - PAD * 2.0 + 8.0, 184.0 - TOP - 14.0);
    s.fill(well, 20.0, ink::WELL);
    if w.shelf.is_empty() {
        empty(&mut s, glyph::SHELF, "Drop files here", "Drag them back out wherever you need them");
        return s;
    }
    let step = 72.0;
    let from = w.shelf_from.min(w.shelf.len().saturating_sub(1));
    for (i, item) in w.shelf.iter().enumerate().skip(from).take(SHELF_ROOM) {
        let r = rect(well.x + 18.0 + (i - from) as f32 * step, well.y + 10.0, step, 92.0);
        s.fill(r, 14.0, p.fill(r, Color::white(0.0)));
        s.image(rect(r.x + 12.0, r.y + 8.0, 48.0, 48.0), 8.0, ImageKey::File(item.path.clone()));
        s.put(rect(r.x + 4.0, r.y + 60.0, r.w - 8.0, 28.0), item.name.clone(), Type::Caption, false, Align::Center, 2, ink::SECONDARY);
        s.hit(r, Action::ShelfItem(i), item.name.clone());
        if p.over(r) {
            let close = rect(r.right() - 24.0, r.y + 2.0, 22.0, 22.0);
            s.fill(close, 11.0, Color::black(0.55));
            s.icon(close, glyph::CLOSE, 9.0, ink::PRIMARY);
            s.hit(close, Action::ShelfRemove(i), format!("Take {} off the shelf", item.name));
        }
    }
    if from > 0 {
        s.icon_button(rect(well.x + 1.0, well.y + 42.0, 18.0, 30.0), glyph::LEFT, 10.0, ink::SECONDARY, p, Action::ShelfScroll(-1), "Earlier files");
    }
    if w.shelf.len() > from + SHELF_ROOM {
        s.icon_button(rect(well.right() - 19.0, well.y + 42.0, 18.0, 30.0), glyph::RIGHT, 10.0, ink::SECONDARY, p, Action::ShelfScroll(1), "More files");
    }
    s
}

fn device_tile(s: &mut Island, r: Rect, glyph: char, name: &str, battery: Option<(u8, bool)>) {
    s.fill(r, 16.0, ink::WELL);
    let ring = rect(r.x + 10.0, r.y + 9.0, 34.0, 34.0);
    if let Some((b, charging)) = battery {
        s.items.push(Item::Ring { rect: ring, width: 3.0, progress: b as f32 / 100.0, color: battery_color(b, charging), track: Color::white(0.14) });
    }
    s.icon(ring, glyph, 14.0, ink::PRIMARY);
    let words = rect(r.x + 54.0, r.y + 9.0, r.w - 62.0, 17.0);
    s.bold(words, name, Type::Small, ink::PRIMARY);
    let more = battery.map_or("Connected".into(), |(b, c)| if c { format!("{b}%, charging") } else { format!("{b}%") });
    s.text(words.moved(0.0, 17.0), more, Type::Caption, ink::SECONDARY);
}

fn devices(w: &World, p: &Pointer) -> Island {
    let inner = OPEN_WIDTH - PAD * 2.0;
    let mut tiles: Vec<(char, String, Option<(u8, bool)>)> = vec![];
    if let Some(b) = w.battery {
        tiles.push(('\u{E7F8}', "This PC".into(), Some((b.percent, b.plugged))));
    }
    tiles.extend(w.devices.iter().map(|Device { name, kind, battery, .. }| (kind.glyph(), name.clone(), battery.map(|b| (b, false)))));
    tiles.truncate(6);
    let outputs: &[_] = w.audio.as_ref().map_or(&[], |a| &a.outputs);
    let shown = outputs.len().min(4);
    let rows = tiles.len().div_ceil(3) as f32;
    let mut h = TOP + 44.0;
    if shown > 1 {
        h += 38.0;
    }
    h += rows * 60.0 + PAD - if rows > 0.0 { 0.0 } else { 8.0 };
    let mut s = Scene::new(OPEN_WIDTH, h);

    let halves = if w.brightness.is_some() && w.audio.is_some() { 2.0 } else { 1.0 };
    let each = (inner - 12.0 * (halves - 1.0)) / halves;
    let mut x = PAD;
    if w.audio.is_some() {
        let r = rect(x, TOP, each, 40.0);
        s.fill(r, 20.0, ink::WELL);
        volume_slider(&mut s, w, rect(r.x + 6.0, r.y, r.w - 24.0, r.h), p);
        x += each + 12.0;
    }
    if let Some(b) = w.brightness {
        let r = rect(x, TOP, each, 40.0);
        s.fill(r, 20.0, ink::WELL);
        s.icon(rect(r.x + 6.0, r.y + 5.0, 30.0, 30.0), glyph::SUN, 15.0, ink::SECONDARY);
        let line = rect(r.x + 42.0, r.y, r.w - 60.0, r.h);
        s.bar(line.center(line.w, if p.over(line) { 6.0 } else { 4.0 }), b, Color::white(0.9));
        s.slider(line, Action::Brightness, "Brightness");
    }
    let mut y = TOP + 50.0;
    if shown > 1 {
        let each = (inner - 6.0 * (shown - 1) as f32) / shown as f32;
        for (i, o) in outputs.iter().take(shown).enumerate() {
            let on = w.audio.as_ref().is_some_and(|a| a.current == o.id);
            let r = rect(PAD + i as f32 * (each + 6.0), y, each, 28.0);
            s.fill(r, 14.0, if on { ink::SELECTED } else { p.fill(r, ink::WELL) });
            s.put(r.inset(6.0).center(each - 20.0, 28.0), o.name.clone(), Type::Small, on, Align::Center, 1, if on { ink::PRIMARY } else { ink::SECONDARY });
            s.hit(r, Action::Output(i), format!("Play sound on {}", o.name));
        }
        y += 38.0;
    }
    let each = (inner - 16.0) / 3.0;
    for (i, (g, name, battery)) in tiles.iter().enumerate() {
        let r = rect(PAD + (i % 3) as f32 * (each + 8.0), y + (i / 3) as f32 * 60.0, each, 52.0);
        device_tile(&mut s, r, *g, name, *battery);
    }
    s
}

/// A full world, for pictures and tests.
pub fn sample(now: f64) -> World {
    use crate::world::*;
    let mut w = World {
        now,
        media: vec![
            Media {
                id: "a".into(),
                app: "Spotify".into(),
                title: "Midnight City".into(),
                artist: "M83".into(),
                cover: Some(1),
                colors: Some([Color::hex(0xE0529C), Color::hex(0x5B6CFF)]),
                playing: true,
                position: 72.0,
                at: now,
                length: 243.0,
                rate: 1.0,
                can_next: true,
                can_previous: true,
                can_seek: true,
                ..Default::default()
            },
            Media { id: "b".into(), app: "Microsoft Edge".into(), title: "How springs work".into(), ..Default::default() },
        ],
        audio: Some(Audio {
            volume: 0.62,
            muted: false,
            current: "1".into(),
            outputs: vec![Output { id: "1".into(), name: "Speakers".into() }, Output { id: "2".into(), name: "WH-1000XM5".into() }, Output { id: "3".into(), name: "Studio Display".into() }],
        }),
        brightness: Some(0.8),
        battery: Some(Battery { percent: 76, plugged: false, charging: false, minutes: Some(312) }),
        devices: vec![
            Device { id: "h".into(), name: "WH-1000XM5".into(), kind: DeviceKind::Headphones, battery: Some(64) },
            Device { id: "m".into(), name: "MX Master 3S".into(), kind: DeviceKind::Mouse, battery: Some(18) },
            Device { id: "k".into(), name: "Keychron K2".into(), kind: DeviceKind::Keyboard, battery: None },
        ],
        ..Default::default()
    };
    w.timers.start("Pasta", 540.0, now - 97.0);
    w
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::world::ShelfItem;

    /// Nothing may hang over the edge, and everything must be big enough to hit.
    fn check(name: &str, s: &Island) {
        let whole = rect(0.0, 0.0, s.w, s.h);
        assert!(s.w <= 640.0 && s.h <= 360.0, "{name} is too big: {}x{}", s.w, s.h);
        for item in &s.items {
            let r = match item {
                Item::Fill { rect, .. } | Item::Gradient { rect, .. } | Item::Stroke { rect, .. } | Item::Text { rect, .. } | Item::Icon { rect, .. } | Item::Image { rect, .. } | Item::Ring { rect, .. } => *rect,
                _ => continue,
            };
            assert!(r.inside(whole), "{name}: {item:?} hangs over {whole:?}");
        }
        for h in &s.hits {
            assert!(h.rect.inside(whole), "{name}: {h:?}");
            assert!(h.rect.w >= 18.0 && h.rect.h >= 15.0, "{name}: too small to hit {h:?}");
            assert!(!h.label.is_empty(), "{name}: unnamed button {h:?}");
        }
    }

    fn worlds() -> Vec<World> {
        let full = sample(1000.0);
        let mut long = full.clone();
        long.media[0].title = "A title that goes on for quite a lot longer than any island could be".into();
        long.media[0].artist = "An orchestra with an equally long and winding name".into();
        long.shelf = (0..9).map(|i| ShelfItem { path: format!("C:\\{i}"), name: format!("A file with a long name {i}.png") }).collect();
        long.shelf_from = 2;
        for i in 0..4 {
            long.timers.start("", 4000.0 + i as f64, 1000.0);
        }
        long.devices.extend(long.devices.clone());
        let mut muted = full.clone();
        muted.audio.as_mut().unwrap().muted = true;
        muted.brightness = None;
        muted.media.truncate(1);
        muted.media[0].length = 0.0;
        muted.media[0].playing = false;
        vec![World::default(), full, long, muted]
    }

    #[test]
    fn everything_fits() {
        let pointers = [None, Some((60.0, 80.0)), Some((400.0, 130.0))];
        for (n, w) in worlds().iter().enumerate() {
            check(&format!("closed {n}"), &closed(w, false));
            check(&format!("tucked {n}"), &closed(w, true));
            for tab in [Tab::Music, Tab::Timers, Tab::Shelf, Tab::Devices] {
                for at in pointers {
                    check(&format!("{tab:?} {n}"), &open(w, tab, &[], &Pointer { at, down: false }));
                }
            }
            let d = w.devices.first().cloned().unwrap_or_default();
            for k in [Peek::Track, Peek::Volume, Peek::Brightness, Peek::Battery, Peek::Device(d), Peek::TimerDone("Pasta".into()), Peek::TimerDone(String::new())] {
                check(&format!("{k:?} {n}"), &peek(w, &k));
            }
        }
    }

    #[test]
    fn buttons_never_sit_on_each_other() {
        for w in worlds() {
            for tab in [Tab::Music, Tab::Timers, Tab::Devices] {
                let s = open(&w, tab, &[], &Pointer::default());
                for (i, a) in s.hits.iter().enumerate() {
                    for b in &s.hits[i + 1..] {
                        let apart = a.rect.right() <= b.rect.x + 0.1 || b.rect.right() <= a.rect.x + 0.1 || a.rect.bottom() <= b.rect.y + 0.1 || b.rect.bottom() <= a.rect.y + 0.1;
                        assert!(apart, "{tab:?}: {} and {} overlap", a.label, b.label);
                    }
                }
            }
        }
    }

    #[test]
    fn play_button_plays() {
        let s = open(&sample(0.0), Tab::Music, &[], &Pointer::default());
        let play = s.hits.iter().find(|h| h.label == "Pause").unwrap().rect;
        assert_eq!(s.hit_at(play.x + 20.0, play.y + 20.0).unwrap().0.action, Action::PlayPause);
    }
}
