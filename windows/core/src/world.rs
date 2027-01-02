//! Everything the island knows right now. Filled in by the Windows side, read by the screens.

use crate::color::Color;
use crate::scene::ImageKey;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Media {
    /// Windows' own name for the player; how we tell one from another.
    pub id: String,
    pub app: String,
    pub icon: Option<ImageKey>,
    pub title: String,
    pub artist: String,
    pub cover: Option<u64>,
    pub colors: Option<[Color; 2]>,
    pub playing: bool,
    /// Where the song was, in seconds, at clock time `at`.
    pub position: f64,
    pub at: f64,
    pub length: f64,
    pub rate: f64,
    pub can_next: bool,
    pub can_previous: bool,
    pub can_seek: bool,
}

impl Media {
    /// Worked out from the last report, so nobody has to ask the player every second.
    pub fn elapsed(&self, now: f64) -> f64 {
        let moved = if self.playing { (now - self.at).max(0.0) * if self.rate > 0.0 { self.rate } else { 1.0 } } else { 0.0 };
        let at = (self.position + moved).max(0.0);
        if self.length > 0.0 { at.min(self.length) } else { at }
    }
}

/// A readable name for a player, for when Windows has none: "Spotify.exe" is Spotify.
pub fn player_name(id: &str) -> String {
    let file = id.rsplit(['\\', '/']).next().unwrap_or(id);
    let base = file.split('!').next().unwrap_or(file).split('_').next().unwrap_or(file);
    let base = base.strip_suffix(".exe").or(base.strip_suffix(".EXE")).unwrap_or(base);
    match base.to_lowercase().as_str() {
        "msedge" | "microsoftedge" => return "Microsoft Edge".into(),
        "308046b0af4a39cb" | "firefox" => return "Firefox".into(),
        "vlc" => return "VLC".into(),
        _ => {}
    }
    // Store apps are called Publisher.App.
    let last = base.rsplit('.').next().filter(|l| l.len() > 2).unwrap_or(base);
    let mut c = last.chars();
    c.next().map_or(String::new(), |f| f.to_uppercase().chain(c).collect())
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Output {
    pub id: String,
    pub name: String,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Audio {
    pub volume: f32,
    pub muted: bool,
    /// The id of the output in use.
    pub current: String,
    pub outputs: Vec<Output>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Battery {
    pub percent: u8,
    pub plugged: bool,
    pub charging: bool,
    /// Minutes until empty, when Windows knows.
    pub minutes: Option<u32>,
}

impl Battery {
    /// Worth a word: the charger came or went, or it just became low.
    pub fn is_news(&self, before: &Battery) -> bool {
        let fell_to = |p| self.percent <= p && before.percent > p && !self.plugged;
        self.plugged != before.plugged || fell_to(20) || fell_to(10) || fell_to(5)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum DeviceKind {
    Headphones,
    Speaker,
    Mouse,
    Keyboard,
    Gamepad,
    Phone,
    Pen,
    #[default]
    Other,
}

impl DeviceKind {
    /// Bluetooth's own number for what a thing is: major and minor class.
    pub fn from_class(major: u32, minor: u32) -> Self {
        match (major, minor) {
            (4, 5) => Self::Speaker,
            (4, _) => Self::Headphones,
            (2, _) => Self::Phone,
            // For peripherals, the two upper bits of the minor class say keyboard or pointer.
            (5, m) => match (m >> 4, m & 0xF) {
                (_, 1 | 2) => Self::Gamepad,
                (_, 7) => Self::Pen,
                (1 | 3, _) => Self::Keyboard,
                (2, _) => Self::Mouse,
                _ => Self::Other,
            },
            _ => Self::Other,
        }
    }
    /// Low-energy things often don't say what they are, but their name does.
    pub fn or_by_name(self, name: &str) -> Self {
        if self != Self::Other {
            return self;
        }
        let n = name.to_lowercase();
        let has = |words: &[&str]| words.iter().any(|w| n.contains(w));
        match () {
            _ if has(&["mouse", "mx master", "mx anywhere", "trackball"]) => Self::Mouse,
            _ if has(&["keyboard", "keychron", "keys"]) => Self::Keyboard,
            _ if has(&["pods", "buds", "headphone", "headset", "earbud"]) => Self::Headphones,
            _ if has(&["controller", "gamepad", "dualsense"]) => Self::Gamepad,
            _ if has(&["pen", "stylus"]) => Self::Pen,
            _ => Self::Other,
        }
    }
    pub fn glyph(self) -> char {
        match self {
            Self::Headphones => '\u{E7F6}',
            Self::Speaker => '\u{E7F5}',
            Self::Mouse => '\u{E962}',
            Self::Keyboard => '\u{E765}',
            Self::Gamepad => '\u{E7FC}',
            Self::Phone => '\u{E8EA}',
            Self::Pen => '\u{E76D}',
            Self::Other => '\u{E702}',
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Device {
    pub id: String,
    pub name: String,
    pub kind: DeviceKind,
    pub battery: Option<u8>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Timer {
    pub id: u32,
    pub label: String,
    pub total: f64,
    /// Clock time it ends, while running.
    pub ends: f64,
    /// Seconds left, while paused.
    pub paused: Option<f64>,
}

impl Timer {
    pub fn left(&self, now: f64) -> f64 {
        self.paused.unwrap_or(self.ends - now).max(0.0)
    }
    /// How much is still to go, 1 to 0.
    pub fn part(&self, now: f64) -> f32 {
        if self.total > 0.0 { (self.left(now) / self.total).clamp(0.0, 1.0) as f32 } else { 0.0 }
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Timers {
    pub list: Vec<Timer>,
    next: u32,
}

impl Timers {
    pub fn start(&mut self, label: &str, seconds: f64, now: f64) -> u32 {
        self.next += 1;
        self.list.push(Timer { id: self.next, label: label.into(), total: seconds, ends: now + seconds, paused: None });
        self.next
    }
    pub fn toggle(&mut self, id: u32, now: f64) {
        if let Some(t) = self.list.iter_mut().find(|t| t.id == id) {
            match t.paused.take() {
                Some(left) => t.ends = now + left,
                None => t.paused = Some((t.ends - now).max(0.0)),
            }
        }
    }
    pub fn add(&mut self, id: u32, seconds: f64, now: f64) {
        if let Some(t) = self.list.iter_mut().find(|t| t.id == id) {
            match &mut t.paused {
                Some(left) => *left += seconds,
                None => t.ends = t.ends.max(now) + seconds,
            }
            t.total = t.total.max(t.left(now));
        }
    }
    pub fn cancel(&mut self, id: u32) {
        self.list.retain(|t| t.id != id);
    }
    /// Takes out the ones that have finished.
    pub fn finished(&mut self, now: f64) -> Vec<Timer> {
        let done = |t: &Timer| t.paused.is_none() && t.ends <= now + 0.02;
        let out = self.list.iter().filter(|t| done(t)).cloned().collect();
        self.list.retain(|t| !done(t));
        out
    }
    /// The running one that ends first, else any paused one.
    pub fn soonest(&self) -> Option<&Timer> {
        let running = self.list.iter().filter(|t| t.paused.is_none()).min_by(|a, b| a.ends.total_cmp(&b.ends));
        running.or(self.list.first())
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct ShelfItem {
    pub path: String,
    pub name: String,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct World {
    pub now: f64,
    pub media: Vec<Media>,
    /// The player the user picked; otherwise we follow whichever is playing.
    pub picked: Option<String>,
    pub audio: Option<Audio>,
    /// None when no screen here lets us change its brightness.
    pub brightness: Option<f32>,
    pub battery: Option<Battery>,
    pub devices: Vec<Device>,
    pub timers: Timers,
    pub shelf: Vec<ShelfItem>,
    /// The first shelf item in view.
    pub shelf_from: usize,
}

impl World {
    pub fn media(&self) -> Option<&Media> {
        let picked = self.picked.as_ref().and_then(|p| self.media.iter().find(|m| &m.id == p));
        picked.or_else(|| self.media.iter().find(|m| m.playing)).or(self.media.first())
    }

    /// Seconds until a closed or open island would look different just from time passing.
    /// None means nothing on it depends on the time, so no timer runs at all.
    pub fn next_change(&self, open: bool, tab: Tab) -> Option<f64> {
        let to_next_second = |left: f64| (left.fract() + 0.004).min(1.0);
        if open {
            let t = self.timers.soonest().filter(|t| t.paused.is_none()).map(|t| t.left(self.now));
            let digits = match tab {
                Tab::Music => self.media().filter(|m| m.playing && m.length > 0.0).map(|m| {
                    let rate = if m.rate > 0.0 { m.rate } else { 1.0 };
                    (1.0 - m.elapsed(self.now).fract()) / rate + 0.004
                }),
                Tab::Timers => t.map(to_next_second),
                _ => None,
            };
            // A timer must go off on time, whatever is on the screen.
            return [digits, t].into_iter().flatten().reduce(f64::min).map(|s| s.max(0.05));
        }
        // Closed, a timer shows whole minutes until the last one, so it only wakes once a minute.
        let t = self.timers.soonest().filter(|t| t.paused.is_none())?;
        let left = t.left(self.now);
        Some(if left <= 60.0 { to_next_second(left).max(0.05) } else { ((left - 60.0) % 60.0 + 0.01).max(0.05) })
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum Tab {
    #[default]
    Music,
    Timers,
    Shelf,
    Devices,
    /// A tab the private add-on brings.
    Pro(u8),
}

/// A short message the island shows by itself.
#[derive(Clone, Debug, PartialEq)]
pub enum Peek {
    Track,
    Volume,
    Brightness,
    Battery,
    Device(Device),
    TimerDone(String),
    Say { glyph: char, text: String },
}

/// 0:07, 3:42, 1:02:09
pub fn clock_text(seconds: f64) -> String {
    let s = seconds.max(0.0) as u64;
    let (h, m, s) = (s / 3600, s / 60 % 60, s % 60);
    if h > 0 { format!("{h}:{m:02}:{s:02}") } else { format!("{m}:{s:02}") }
}

/// What is left on a timer, rounded up so it ends on zero, not before it.
pub fn left_text(seconds: f64) -> String {
    clock_text((seconds - 0.02).max(0.0).ceil())
}

/// For the closed island: "12 min", then seconds in the last minute.
pub fn left_short(seconds: f64) -> String {
    if seconds <= 60.0 {
        left_text(seconds)
    } else if seconds <= 3600.0 {
        format!("{} min", ((seconds - 0.02) / 60.0).ceil() as u64)
    } else {
        let m = ((seconds - 0.02) / 60.0).ceil() as u64;
        format!("{} h {:02}", m / 60, m % 60)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_song_moves_on_without_being_asked() {
        let mut m = Media { playing: true, position: 10.0, at: 100.0, length: 60.0, rate: 1.0, ..Default::default() };
        assert_eq!(m.elapsed(105.0), 15.0);
        assert_eq!(m.elapsed(500.0), 60.0, "never past the end");
        m.playing = false;
        assert_eq!(m.elapsed(105.0), 10.0);
    }

    #[test]
    fn players_have_readable_names() {
        for (id, name) in [
            ("Spotify.exe", "Spotify"),
            ("SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify", "SpotifyMusic"),
            ("chrome", "Chrome"),
            ("MSEdge", "Microsoft Edge"),
            ("308046B0AF4A39CB", "Firefox"),
            ("C:\\Apps\\foobar2000.exe", "Foobar2000"),
            ("", ""),
        ] {
            assert_eq!(player_name(id), name);
        }
    }

    #[test]
    fn follows_what_plays_unless_someone_chose() {
        let m = |id: &str, playing| Media { id: id.into(), playing, ..Default::default() };
        let mut w = World { media: vec![m("a", false), m("b", true)], ..Default::default() };
        assert_eq!(w.media().unwrap().id, "b");
        w.picked = Some("a".into());
        assert_eq!(w.media().unwrap().id, "a");
        w.picked = Some("gone".into());
        assert_eq!(w.media().unwrap().id, "b");
    }

    #[test]
    fn timers_pause_grow_and_finish() {
        let mut t = Timers::default();
        let id = t.start("Tea", 180.0, 0.0);
        t.toggle(id, 60.0);
        assert_eq!(t.list[0].left(999.0), 120.0);
        t.toggle(id, 1000.0);
        t.add(id, 60.0, 1000.0);
        assert_eq!(t.list[0].left(1000.0), 180.0);
        assert!(t.finished(1100.0).is_empty());
        assert_eq!(t.finished(1180.0)[0].label, "Tea");
        assert!(t.list.is_empty());
    }

    #[test]
    fn nothing_ticks_without_a_reason() {
        let mut w = World::default();
        for tab in [Tab::Music, Tab::Timers, Tab::Shelf, Tab::Devices] {
            assert_eq!(w.next_change(true, tab), None);
        }
        assert_eq!(w.next_change(false, Tab::Music), None);
        w.media.push(Media { playing: true, length: 200.0, rate: 1.0, ..Default::default() });
        assert_eq!(w.next_change(false, Tab::Music), None, "a closed island with music is still");
        assert!(w.next_change(true, Tab::Music).unwrap() <= 1.01);
        w.timers.start("", 600.0, 0.0);
        let wait = w.next_change(false, Tab::Music).unwrap();
        assert!(wait < 0.1 || wait > 59.0, "{wait}");
        w.now = 30.0;
        assert!((w.next_change(false, Tab::Music).unwrap() - 30.01).abs() < 0.01);
    }

    #[test]
    fn times_read_well() {
        assert_eq!(clock_text(3729.0), "1:02:09");
        assert_eq!(left_text(59.5), "1:00");
        assert_eq!(left_text(0.0), "0:00");
        assert_eq!(left_short(600.0), "10 min");
        assert_eq!(left_short(601.0), "11 min");
        assert_eq!(left_short(45.0), "0:45");
        assert_eq!(left_short(5400.0), "1 h 30");
    }

    #[test]
    fn bluetooth_classes() {
        assert_eq!(DeviceKind::from_class(4, 6), DeviceKind::Headphones);
        assert_eq!(DeviceKind::from_class(5, 0x20), DeviceKind::Mouse);
        assert_eq!(DeviceKind::from_class(5, 0x10), DeviceKind::Keyboard);
        assert_eq!(DeviceKind::from_class(5, 2), DeviceKind::Gamepad);
        assert_eq!(DeviceKind::Other.or_by_name("MX Master 3S"), DeviceKind::Mouse);
        assert_eq!(DeviceKind::Phone.or_by_name("Keys"), DeviceKind::Phone);
    }

    #[test]
    fn the_battery_only_speaks_up_when_it_matters() {
        let b = |percent, plugged| Battery { percent, plugged, ..Default::default() };
        assert!(b(80, true).is_news(&b(80, false)));
        assert!(b(20, false).is_news(&b(21, false)));
        assert!(!b(19, false).is_news(&b(20, false)));
        assert!(!b(20, true).is_news(&b(21, true)));
    }
}
