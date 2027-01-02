mod app;
mod gfx;
mod island;
mod paint;
mod paths;
mod queue;
mod shot;
mod stage;
mod window;

use std::sync::OnceLock;
use std::time::Instant;

use paths::log;
use windows::Win32::Foundation::{ERROR_ALREADY_EXISTS, GetLastError, LRESULT, RECT, RPC_E_CHANGED_MODE};
use windows::Win32::System::Com::{COINIT_APARTMENTTHREADED, CoInitializeEx};
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::System::WinRT::{CreateDispatcherQueueController, DQTAT_COM_STA, DQTYPE_THREAD_CURRENT, DispatcherQueueOptions};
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

        let hub = window::Window::new("Veylit hub", WS_POPUP, WS_EX_TOOLWINDOW, RECT::default(), None, |_, msg, _, l| {
            if msg == queue::WM_JOB {
                queue::received(l);
                return Some(LRESULT(0));
            }
            if msg == WM_APP + 2 {
                queue::then(|app| app.island(0, veylit_core::island::Event::Toggle));
                return Some(LRESULT(0));
            }
            None
        })?;
        let mut app = app::App::new()?;
        app.start()?;
        queue::install(app, hub.0);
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
