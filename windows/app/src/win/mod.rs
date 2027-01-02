mod app;
mod audio;
mod devices;
mod gfx;
mod island;
mod media;
mod paint;
mod paths;
mod pictures;
mod power;
mod queue;
mod shell;
mod shot;
mod stage;
mod system;
mod window;

use std::cell::RefCell;
use std::rc::Rc;
use std::sync::OnceLock;
use std::time::Instant;

use paths::{OrLog, log};
use windows::Win32::Foundation::{ERROR_ALREADY_EXISTS, GetLastError, HWND, LPARAM, LRESULT, RECT, RPC_E_CHANGED_MODE, WPARAM};
use windows::Win32::System::Com::{COINIT_APARTMENTTHREADED, CoInitializeEx};
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::System::WinRT::{CreateDispatcherQueueController, DQTAT_COM_STA, DQTYPE_THREAD_CURRENT, DispatcherQueueOptions};
use windows::Win32::UI::Shell::NIN_SELECT;
use windows::Win32::UI::HiDpi::{DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, SetProcessDpiAwarenessContext};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{Result, w};

/// Seconds since the app started.
pub fn clock() -> f64 {
    static START: OnceLock<Instant> = OnceLock::new();
    START.get_or_init(Instant::now).elapsed().as_secs_f64()
}

/// Windows 11 blurs what's behind for us, unless the user turned see-through effects off.
pub fn can_blur() -> bool {
    use windows::UI::ViewManagement::UISettings;
    build() >= 22000 && UISettings::new().and_then(|s| s.AdvancedEffectsEnabled()).unwrap_or(false)
}

/// The Windows build number, such as 22631.
pub fn build() -> u32 {
    use windows::Wdk::System::SystemServices::RtlGetVersion;
    let mut v = windows::Win32::System::SystemInformation::OSVERSIONINFOW::default();
    v.dwOSVersionInfoSize = size_of_val(&v) as u32;
    unsafe {
        let _ = RtlGetVersion(&mut v);
    }
    v.dwBuildNumber
}

pub fn run() -> i32 {
    clock();
    match start() {
        Ok(code) => code,
        Err(e) => {
            log(&format!("could not start: {e}"));
            1
        }
    }
}

fn start() -> Result<i32> {
    let shot = shot::asked();
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let _one = CreateMutexW(None, false, w!("VeylitIsland"))?;
        if GetLastError() == ERROR_ALREADY_EXISTS && shot.is_none() {
            // Already running: ask that one to open instead.
            if let Ok(other) = FindWindowW(None, w!("Veylit hub")) {
                let _ = PostMessageW(Some(other), WM_APP + 2, Default::default(), Default::default());
            }
            return Ok(0);
        }
        let com = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        if com.is_err() && com != RPC_E_CHANGED_MODE {
            com.ok()?;
        }
        let _dispatcher = CreateDispatcherQueueController(DispatcherQueueOptions {
            dwSize: size_of::<DispatcherQueueOptions>() as u32,
            threadType: DQTYPE_THREAD_CURRENT,
            apartmentType: DQTAT_COM_STA,
        })?;
        window::register()?;
        log(&format!("Veylit {} on build {}, blur {}", env!("CARGO_PKG_VERSION"), build(), can_blur()));

        let hub = window::Window::new("Veylit hub", WS_POPUP, WS_EX_TOOLWINDOW, RECT::default(), None, hub_says)?;
        let mut app = app::App::new(hub.0)?;
        app.demo = shot.is_some();
        app.build_islands();
        queue::install(app, hub.0);
        queue::then(|app| app.listen());
        if let Some(dir) = shot {
            shot::begin(dir);
        }

        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).0 > 0 {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        queue::uninstall();
        Ok(msg.wParam.0 as i32)
    }
}

/// Waits for a flurry of display changes to settle before doing anything about it.
const SETTLE: usize = 1;

/// The hidden window everything from Windows arrives at: shortcuts, the tray, power, displays.
fn hub_says(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> Option<LRESULT> {
    use system::{Command, KEY_CLIPBOARD, KEY_ISLAND};
    static TASKBAR: OnceLock<u32> = OnceLock::new();
    let taskbar = *TASKBAR.get_or_init(|| unsafe { RegisterWindowMessageW(w!("TaskbarCreated")) });
    let menu = || {
        // Copied out first: the menu runs its own loop and the app must be free meanwhile.
        let chosen = Rc::new(RefCell::new(None));
        let to = chosen.clone();
        queue::then(move |app| {
            app.hold(true);
            *to.borrow_mut() = Some(app.settings.clone());
        });
        let settings = chosen.borrow_mut().take();
        let command = settings.and_then(|s| system::menu(hwnd, &s));
        queue::then(move |app| {
            app.hold(false);
            if let Some(c) = command {
                app.command(c);
            }
        });
    };
    match msg {
        queue::WM_JOB => queue::received(lp),
        // A second copy was started.
        m if m == WM_APP + 2 => queue::then(|app| app.toggle()),
        system::WM_MENU => menu(),
        system::WM_TRAY => match (lp.0 & 0xFFFF) as u32 {
            // A click, or Enter with the keyboard on it.
            NIN_SELECT | 1025 => queue::then(|app| app.toggle()),
            WM_CONTEXTMENU => menu(),
            _ => {}
        },
        system::WM_EDGE => queue::then(|app| app.look_for_full_screen()),
        WM_HOTKEY => {
            let c = match wp.0 as i32 {
                KEY_ISLAND => Command::Island,
                KEY_CLIPBOARD => Command::Clipboard,
                _ => Command::Notes,
            };
            queue::then(move |app| app.command(c));
        }
        WM_POWERBROADCAST => {
            queue::then(|app| {
                app.battery_changed();
                app.refresh_all();
            });
            return Some(LRESULT(1));
        }
        WM_DISPLAYCHANGE | WM_SETTINGCHANGE => {
            unsafe { SetTimer(Some(hwnd), SETTLE, 400, None) };
            return None;
        }
        WM_TIMER if wp.0 == SETTLE => {
            unsafe { KillTimer(Some(hwnd), SETTLE) }.or_log("settle");
            queue::then(|app| app.check_surroundings());
        }
        m if m == taskbar => queue::then(|app| app.taskbar_came_back()),
        _ => return None,
    }
    Some(LRESULT(0))
}
