//! Plain windows, without the ceremony.

use std::cell::RefCell;
use std::collections::HashMap;

use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::{GetMonitorInfoW, HMONITOR, MONITORINFO, MonitorFromPoint, MONITOR_DEFAULTTOPRIMARY};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::HiDpi::{GetDpiForMonitor, MDT_EFFECTIVE_DPI};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{HSTRING, PCWSTR, Result, w};

/// Handles one message, or says `None` to let Windows do its usual thing.
type Handler = std::rc::Rc<dyn Fn(HWND, u32, WPARAM, LPARAM) -> Option<LRESULT>>;

thread_local! {
    static HANDLERS: RefCell<HashMap<isize, Handler>> = RefCell::default();
    static BEING_BORN: RefCell<Option<Handler>> = const { RefCell::new(None) };
}

const CLASS: PCWSTR = w!("VeylitWindow");

pub fn instance() -> HINSTANCE {
    unsafe { GetModuleHandleW(None).map(Into::into).unwrap_or_default() }
}

unsafe extern "system" fn procedure(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    if msg == WM_NCCREATE
        && let Some(h) = BEING_BORN.with(|b| b.borrow_mut().take())
    {
        HANDLERS.with(|m| m.borrow_mut().insert(hwnd.0 as isize, h));
    }
    let handler = HANDLERS.with(|m| m.borrow().get(&(hwnd.0 as isize)).cloned());
    let answer = handler.and_then(|h| h(hwnd, msg, wp, lp));
    if msg == WM_NCDESTROY {
        HANDLERS.with(|m| m.borrow_mut().remove(&(hwnd.0 as isize)));
    }
    answer.unwrap_or_else(|| unsafe { DefWindowProcW(hwnd, msg, wp, lp) })
}

pub fn register() -> Result<()> {
    unsafe {
        let class = WNDCLASSEXW {
            cbSize: size_of::<WNDCLASSEXW>() as u32,
            style: CS_DBLCLKS,
            lpfnWndProc: Some(procedure),
            hInstance: instance(),
            hCursor: LoadCursorW(None, IDC_ARROW)?,
            hIcon: app_icon(32),
            hIconSm: app_icon(16),
            lpszClassName: CLASS,
            ..Default::default()
        };
        if RegisterClassExW(&class) == 0 { Err(windows::core::Error::from_thread()) } else { Ok(()) }
    }
}

/// The icon built into the exe. Falls back to Windows' plain one.
pub fn app_icon(size: i32) -> HICON {
    unsafe {
        LoadImageW(Some(instance()), PCWSTR(1 as _), IMAGE_ICON, size, size, LR_SHARED)
            .map(|h| HICON(h.0))
            .or_else(|_| LoadIconW(None, IDI_APPLICATION))
            .unwrap_or_default()
    }
}

/// A window that goes away when this is dropped.
pub struct Window(pub HWND);

impl Window {
    pub fn new(
        title: &str,
        style: WINDOW_STYLE,
        ex: WINDOW_EX_STYLE,
        at: RECT,
        parent: Option<HWND>,
        handler: impl Fn(HWND, u32, WPARAM, LPARAM) -> Option<LRESULT> + 'static,
    ) -> Result<Self> {
        BEING_BORN.with(|b| *b.borrow_mut() = Some(std::rc::Rc::new(handler)));
        let (w, h) = (at.right - at.left, at.bottom - at.top);
        let hwnd = unsafe { CreateWindowExW(ex, CLASS, &HSTRING::from(title), style, at.left, at.top, w, h, parent, None, Some(instance()), None) };
        BEING_BORN.with(|b| b.borrow_mut().take());
        hwnd.map(Self)
    }

    pub fn place(&self, at: RECT) {
        unsafe {
            let _ = SetWindowPos(self.0, None, at.left, at.top, at.right - at.left, at.bottom - at.top, SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOOWNERZORDER);
        }
    }

    pub fn show(&self, yes: bool) {
        unsafe {
            let _ = ShowWindow(self.0, if yes { SW_SHOWNOACTIVATE } else { SW_HIDE });
        }
    }

    pub fn to_top(&self) {
        unsafe {
            let _ = SetWindowPos(self.0, Some(HWND_TOPMOST), 0, 0, 0, 0, SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER);
        }
    }
}

impl Drop for Window {
    fn drop(&mut self) {
        unsafe {
            let _ = DestroyWindow(self.0);
        }
    }
}

/// A display: its whole area, the part without the taskbar, and its scale.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Display {
    pub handle: isize,
    pub area: RECT,
    pub work: RECT,
    pub scale: f32,
    pub primary: bool,
}

impl Display {
    pub fn of(monitor: HMONITOR) -> Option<Self> {
        unsafe {
            let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
            if !GetMonitorInfoW(monitor, &mut info).as_bool() {
                return None;
            }
            let (mut x, mut y) = (96, 96);
            let _ = GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &mut x, &mut y);
            Some(Self { handle: monitor.0 as isize, area: info.rcMonitor, work: info.rcWork, scale: x as f32 / 96.0, primary: info.dwFlags & 1 == 1 })
        }
    }

    pub fn primary() -> Option<Self> {
        Self::of(unsafe { MonitorFromPoint(POINT::default(), MONITOR_DEFAULTTOPRIMARY) })
    }

    pub fn with_pointer() -> Option<Self> {
        let mut at = POINT::default();
        unsafe {
            GetCursorPos(&mut at).ok()?;
            Self::of(MonitorFromPoint(at, MONITOR_DEFAULTTOPRIMARY))
        }
    }

    pub fn all() -> Vec<Self> {
        use windows::Win32::Graphics::Gdi::{EnumDisplayMonitors, HDC};
        use windows::core::BOOL;
        unsafe extern "system" fn add(m: HMONITOR, _: HDC, _: *mut RECT, list: LPARAM) -> BOOL {
            let list = unsafe { &mut *(list.0 as *mut Vec<Display>) };
            list.extend(Display::of(m));
            true.into()
        }
        let mut list: Vec<Self> = vec![];
        unsafe {
            let _ = EnumDisplayMonitors(None, None, Some(add), LPARAM(&mut list as *mut _ as isize));
        }
        list
    }
}

pub fn xy(l: LPARAM) -> (i32, i32) {
    (l.0 as i16 as i32, (l.0 >> 16) as i16 as i32)
}
