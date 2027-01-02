//! What the user chose. A damaged or older file never loses more than the one bad line.

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::motion::Level;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Displays {
    #[default]
    Primary,
    All,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Style {
    /// Floats just under the edge, blurring what's behind.
    #[default]
    Glass,
    /// Solid black, grown out of the top edge.
    Edge,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub motion: Level,
    pub displays: Displays,
    pub style: Style,
    pub open_on_click: bool,
    pub hide_in_full_screen: bool,
    /// Shrinks to a sliver when there is nothing to say.
    pub tuck: bool,
    pub show_track: bool,
    pub show_volume: bool,
    pub show_battery: bool,
    pub show_devices: bool,
    pub clipboard: bool,
    pub clipboard_days: u32,
    pub clipboard_items: u32,
    /// Exe names that are never recorded, in lower case.
    pub never_record: Vec<String>,
    pub key_island: Option<Hotkey>,
    pub key_clipboard: Option<Hotkey>,
    pub key_notes: Option<Hotkey>,
}

impl Default for Settings {
    fn default() -> Self {
        let key = |c: char| Some(Hotkey { ctrl: true, alt: true, shift: false, win: false, key: c as u32 });
        Self {
            motion: Level::Standard,
            displays: Displays::Primary,
            style: Style::Glass,
            open_on_click: false,
            hide_in_full_screen: true,
            tuck: false,
            show_track: true,
            show_volume: true,
            show_battery: true,
            show_devices: true,
            clipboard: true,
            clipboard_days: 30,
            clipboard_items: 1000,
            // Password managers, before anyone has to think of it.
            never_record: ["1password.exe", "bitwarden.exe", "keepass.exe", "keepassxc.exe", "lastpass.exe", "dashlane.exe", "enpass.exe"].map(String::from).into(),
            key_island: key('I'),
            key_clipboard: key('V'),
            key_notes: key('N'),
        }
    }
}

impl Settings {
    /// Reads each choice by itself, so one bad value can't take the others with it.
    pub fn read(text: &str) -> Self {
        let Ok(Value::Object(saved)) = serde_json::from_str::<Value>(text) else { return Self::default() };
        let Ok(mut all) = serde_json::to_value(Self::default()) else { return Self::default() };
        for (name, value) in saved {
            let Some(old) = all.get(&name).cloned() else { continue };
            all[&name] = value;
            if serde_json::from_value::<Self>(all.clone()).is_err() {
                all[&name] = old;
            }
        }
        serde_json::from_value(all).unwrap_or_default()
    }

    pub fn write(&self) -> String {
        serde_json::to_string_pretty(self).unwrap_or_default()
    }

    pub fn records(&self, exe: &str) -> bool {
        let exe = exe.to_lowercase();
        self.clipboard && !self.never_record.contains(&exe)
    }
}

/// A key pressed together with others, anywhere in Windows. Saved as "Ctrl+Alt+V".
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct Hotkey {
    pub ctrl: bool,
    pub alt: bool,
    pub shift: bool,
    pub win: bool,
    /// Windows' number for the key. Letters and digits are their own capitals.
    pub key: u32,
}

const NAMED: [(&str, u32); 5] = [("Space", 0x20), ("Tab", 0x09), ("Insert", 0x2D), ("Home", 0x24), ("End", 0x23)];

impl Hotkey {
    /// The numbers RegisterHotKey wants.
    pub fn modifiers(self) -> u32 {
        self.alt as u32 | (self.ctrl as u32) << 1 | (self.shift as u32) << 2 | (self.win as u32) << 3
    }

    /// None for a key that would get in the way of normal typing.
    pub fn sensible(self) -> Option<Self> {
        let function = (0x70..=0x87).contains(&self.key);
        let known = function || NAMED.iter().any(|n| n.1 == self.key) || u8::try_from(self.key).is_ok_and(|k| k.is_ascii_uppercase() || k.is_ascii_digit());
        (known && (function || self.ctrl || self.alt || self.win)).then_some(self)
    }
}

impl std::fmt::Display for Hotkey {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        for (on, name) in [(self.ctrl, "Ctrl+"), (self.alt, "Alt+"), (self.shift, "Shift+"), (self.win, "Win+")] {
            if on {
                f.write_str(name)?;
            }
        }
        match self.key {
            k @ 0x70..=0x87 => write!(f, "F{}", k - 0x6F),
            k => match NAMED.iter().find(|n| n.1 == k) {
                Some(n) => f.write_str(n.0),
                None => write!(f, "{}", char::from_u32(k).unwrap_or('?')),
            },
        }
    }
}

impl From<Hotkey> for String {
    fn from(h: Hotkey) -> String {
        h.to_string()
    }
}

impl TryFrom<String> for Hotkey {
    type Error = String;
    fn try_from(text: String) -> Result<Self, String> {
        let mut h = Hotkey { ctrl: false, alt: false, shift: false, win: false, key: 0 };
        for part in text.split('+').map(str::trim) {
            match part.to_lowercase().as_str() {
                "ctrl" => h.ctrl = true,
                "alt" => h.alt = true,
                "shift" => h.shift = true,
                "win" => h.win = true,
                p => {
                    let f = p.strip_prefix('f').and_then(|n| n.parse::<u32>().ok()).filter(|n| (1..=24).contains(n));
                    let named = NAMED.iter().find(|n| n.0.eq_ignore_ascii_case(p)).map(|n| n.1);
                    let one = (p.len() == 1).then(|| p.to_ascii_uppercase().as_bytes()[0] as u32);
                    h.key = f.map(|n| 0x6F + n).or(named).or(one).ok_or_else(|| format!("unknown key {p}"))?;
                }
            }
        }
        h.sensible().ok_or_else(|| format!("not a usable shortcut: {text}"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn survives_a_round_trip_and_a_bad_line() {
        let s = Settings { motion: Level::Lively, clipboard_days: 7, key_notes: None, ..Default::default() };
        assert_eq!(Settings::read(&s.write()), s);
        let broken = r#"{"motion":"lively","clipboard_days":"soon","key_island":"banana","from_the_future":1,"tuck":true}"#;
        let r = Settings::read(broken);
        assert_eq!((r.motion, r.tuck, r.clipboard_days), (Level::Lively, true, 30));
        assert_eq!(r.key_island, Settings::default().key_island);
        assert_eq!(Settings::read("not json"), Settings::default());
    }

    #[test]
    fn shortcuts_read_and_write() {
        for text in ["Ctrl+Alt+V", "Win+Shift+F5", "F9", "Ctrl+Space", "Alt+1"] {
            let h = Hotkey::try_from(text.to_string()).unwrap();
            assert_eq!(Hotkey::try_from(h.to_string()).unwrap(), h, "{text}");
        }
        assert_eq!(Hotkey::try_from("Ctrl+Alt+V".to_string()).unwrap().modifiers(), 3);
        for bad in ["V", "Shift+V", "Ctrl+", "Ctrl+Pancake"] {
            assert!(Hotkey::try_from(bad.to_string()).is_err(), "{bad}");
        }
    }

    #[test]
    fn password_managers_are_never_recorded() {
        let mut s = Settings::default();
        assert!(!s.records("KeePassXC.exe") && s.records("notepad.exe"));
        s.clipboard = false;
        assert!(!s.records("notepad.exe"));
    }
}
