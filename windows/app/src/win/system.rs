//! Veylit's place in Windows: tray icon, shortcuts, starting at login, and staying out of the
//! way of anything that fills the screen.

use veylit_core::motion::Level;
use veylit_core::settings::{Displays, Hotkey, Settings, Style};
use windows::Win32::Foundation::*;
use windows::Win32::System::Registry::*;
use windows::Win32::UI::Accessibility::{HWINEVENTHOOK, SetWinEventHook, UnhookWinEvent};
use windows::Win32::UI::Input::KeyboardAndMouse::{HOT_KEY_MODIFIERS, MOD_NOREPEAT, RegisterHotKey, UnregisterHotKey};
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{HSTRING, PCWSTR, Result, w};

use super::paths::{OrLog, log};
use super::queue::then;
use super::window::{Display, app_icon};

pub const WM_TRAY: u32 = WM_APP + 3;
pub const WM_EDGE: u32 = WM_APP + 4;
/// Asks for the menu, from a button on the island.
pub const WM_MENU: u32 = WM_APP + 5;

pub const KEY_ISLAND: i32 = 1;
pub const KEY_CLIPBOARD: i32 = 2;
pub const KEY_NOTES: i32 = 3;

/// The icon by the clock, there as long as this is.
pub struct Tray(NOTIFYICONDATAW);

impl Tray {
    pub fn new(hub: HWND) -> Self {
        let mut d = NOTIFYICONDATAW {
            cbSize: size_of::<NOTIFYICONDATAW>() as u32,
            hWnd: hub,
            uID: 1,
            uFlags: NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP,
            uCallbackMessage: WM_TRAY,
            hIcon: app_icon(unsafe { GetSystemMetrics(SM_CXSMICON) }),
            ..Default::default()
        };
        for (to, from) in d.szTip.iter_mut().zip("Veylit".encode_utf16()) {
            *to = from;
        }
        d.Anonymous.uVersion = NOTIFYICON_VERSION_4;
        let tray = Self(d);
        tray.add();
        tray
    }

    /// Also called when the taskbar comes back after Explorer restarts.
    pub fn add(&self) {
        unsafe {
            if !Shell_NotifyIconW(NIM_ADD, &self.0).as_bool() {
                log("the tray icon was not accepted yet");
            }
            let _ = Shell_NotifyIconW(NIM_SETVERSION, &self.0);
        }
    }
}

impl Drop for Tray {
    fn drop(&mut self) {
        unsafe {
            let _ = Shell_NotifyIconW(NIM_DELETE, &self.0);
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Command {
    Island,
    Clipboard,
    Notes,
    Settings,
    Motion(Level),
    Displays(Displays),
    Style(Style),
    OpenOnClick,
    HideInFullScreen,
    Tuck,
    StartAtLogin,
    Quit,
}

/// Shows the menu and waits for a choice. Runs its own message loop, so never call it from the
/// queue: everything else would stand still meanwhile.
pub fn menu(hub: HWND, s: &Settings) -> Option<Command> {
    let mut commands = vec![];
    unsafe {
        let root = CreatePopupMenu().ok()?;
        let mut add = |menu: HMENU, text: &str, ticked: bool, c: Command| {
            commands.push(c);
            let tick = if ticked { MF_CHECKED } else { MF_UNCHECKED };
            let _ = AppendMenuW(menu, MF_STRING | tick, commands.len(), &HSTRING::from(text));
        };
        let line = |menu| drop(AppendMenuW(menu, MF_SEPARATOR, 0, PCWSTR::null()));
        let keyed = |name: &str, key: Option<Hotkey>| key.map_or(name.to_string(), |k| format!("{name}\t{k}"));
        add(root, &keyed("Open Veylit", s.key_island), false, Command::Island);
        add(root, &keyed("Clipboard", s.key_clipboard), false, Command::Clipboard);
        add(root, &keyed("Quick notes", s.key_notes), false, Command::Notes);
        line(root);
        let sub = |name: &str| -> Option<HMENU> {
            let m = CreatePopupMenu().ok()?;
            AppendMenuW(root, MF_POPUP, m.0 as usize, &HSTRING::from(name)).ok()?;
            Some(m)
        };
        if let Some(m) = sub("Motion") {
            for (name, level) in [("Calm", Level::Calm), ("Standard", Level::Standard), ("Lively", Level::Lively)] {
                add(m, name, s.motion == level, Command::Motion(level));
            }
        }
        if let Some(m) = sub("Look") {
            add(m, "Floating glass", s.style == Style::Glass, Command::Style(Style::Glass));
            add(m, "Black, from the edge", s.style == Style::Edge, Command::Style(Style::Edge));
            line(m);
            add(m, "Shrink when there is nothing to show", s.tuck, Command::Tuck);
        }
        if let Some(m) = sub("Where") {
            add(m, "Main display", s.displays == Displays::Primary, Command::Displays(Displays::Primary));
            add(m, "Every display", s.displays == Displays::All, Command::Displays(Displays::All));
            line(m);
            add(m, "Hide in full screen", s.hide_in_full_screen, Command::HideInFullScreen);
            add(m, "Open with a click only", s.open_on_click, Command::OpenOnClick);
        }
        add(root, "Settings…", false, Command::Settings);
        add(root, "Start at login", starts_at_login(), Command::StartAtLogin);
        line(root);
        add(root, "Quit Veylit", false, Command::Quit);

        let mut at = POINT::default();
        let _ = GetCursorPos(&mut at);
        // Without this the menu would stay open when clicking elsewhere.
        let _ = SetForegroundWindow(hub);
        let chosen = TrackPopupMenuEx(root, (TPM_RETURNCMD | TPM_RIGHTBUTTON).0, at.x, at.y, hub, None).0;
        let _ = DestroyMenu(root);
        usize::try_from(chosen).ok().and_then(|n| commands.get(n.checked_sub(1)?)).copied()
    }
}

/// Takes the shortcuts, letting go of the old ones first. Returns those another app already has.
pub fn take_keys(hub: HWND, s: &Settings) -> Vec<Hotkey> {
    let mut taken = vec![];
    for (id, key) in [(KEY_ISLAND, s.key_island), (KEY_CLIPBOARD, s.key_clipboard), (KEY_NOTES, s.key_notes)] {
        unsafe {
            let _ = UnregisterHotKey(Some(hub), id);
            if let Some(k) = key
                && RegisterHotKey(Some(hub), id, HOT_KEY_MODIFIERS(k.modifiers()) | MOD_NOREPEAT, k.key).is_err()
            {
                log(&format!("shortcut {k} is already used by another app"));
                taken.push(k);
            }
        }
    }
    taken
}

const RUN: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");

pub fn starts_at_login() -> bool {
    unsafe { RegGetValueW(HKEY_CURRENT_USER, RUN, w!("Veylit"), RRF_RT_REG_SZ, None, None, None) == ERROR_SUCCESS }
}

pub fn start_at_login(yes: bool) -> Result<()> {
    unsafe {
        if !yes {
            return RegDeleteKeyValueW(HKEY_CURRENT_USER, RUN, w!("Veylit")).ok();
        }
        let exe = std::env::current_exe().unwrap_or_default();
        let line: Vec<u16> = format!("\"{}\"", exe.display()).encode_utf16().chain([0]).collect();
        RegSetKeyValueW(HKEY_CURRENT_USER, RUN, w!("Veylit"), REG_SZ.0, Some(line.as_ptr().cast()), (line.len() * 2) as u32).ok()
    }
}

/// Listens for the front window changing and for apps filling the screen. Nothing is polled.
pub struct Edge {
    hook: HWINEVENTHOOK,
    bar: APPBARDATA,
}

impl Edge {
    pub fn new(hub: HWND) -> Self {
        unsafe extern "system" fn front(_: HWINEVENTHOOK, _: u32, _: HWND, _: i32, _: i32, _: u32, _: u32) {
            then(|app| app.went_elsewhere());
        }
        let mut bar = APPBARDATA { cbSize: size_of::<APPBARDATA>() as u32, hWnd: hub, uCallbackMessage: WM_EDGE, ..Default::default() };
        unsafe {
            SHAppBarMessage(ABM_NEW, &mut bar);
            let hook = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, None, Some(front), 0, 0, WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS);
            Self { hook, bar }
        }
    }
}

impl Drop for Edge {
    fn drop(&mut self) {
        unsafe {
            let _ = UnhookWinEvent(self.hook);
            SHAppBarMessage(ABM_REMOVE, &mut self.bar);
        }
    }
}

/// The display that an app fills completely right now, if any.
pub fn filled_display(all: &[Display]) -> Option<isize> {
    unsafe {
        // A game that took the whole graphics card.
        if matches!(SHQueryUserNotificationState(), Ok(QUNS_RUNNING_D3D_FULL_SCREEN)) {
            return all.iter().find(|d| d.primary).map(|d| d.handle);
        }
        let front = GetForegroundWindow();
        if front.is_invalid() || !IsWindowVisible(front).as_bool() {
            return None;
        }
        let mut name = [0u16; 64];
        let n = GetClassNameW(front, &mut name) as usize;
        let name = String::from_utf16_lossy(&name[..n]);
        // The desktop, the Start menu, task view and our own windows are as big as the screen too.
        if matches!(name.as_str(), "Progman" | "WorkerW" | "Shell_TrayWnd" | "Windows.UI.Core.CoreWindow" | "XamlExplorerHostIslandWindow" | "MultitaskingViewFrame" | "ForegroundStaging" | "VeylitWindow") {
            return None;
        }
        let style = WINDOW_STYLE(GetWindowLongPtrW(front, GWL_STYLE) as u32);
        if style.contains(WS_CAPTION) && style.contains(WS_MAXIMIZE) {
            return None;
        }
        let mut r = RECT::default();
        GetWindowRect(front, &mut r).ok()?;
        all.iter().find(|d| r.left <= d.area.left && r.top <= d.area.top && r.right >= d.area.right && r.bottom >= d.area.bottom).map(|d| d.handle)
    }
}

/// Whether the user lets windows animate at all.
pub fn allows_motion() -> bool {
    let mut on = windows::core::BOOL::from(true);
    unsafe {
        let _ = SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, Some((&raw mut on).cast()), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0));
    }
    on.as_bool()
}

pub fn load_settings() -> Settings {
    std::fs::read_to_string(super::paths::home().join("settings.json")).map(|t| Settings::read(&t)).unwrap_or_default()
}

/// Written beside the old file first, so a crash can't leave half of one.
pub fn save_settings(s: &Settings) {
    let (to, draft) = (super::paths::home().join("settings.json"), super::paths::home().join("settings.new"));
    std::fs::write(&draft, s.write()).and_then(|()| std::fs::rename(&draft, &to)).or_log("save settings");
}
