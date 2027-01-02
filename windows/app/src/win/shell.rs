//! Names, icons and windows of other apps.

use std::sync::Arc;

use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::{BITMAP, BITMAPINFO, BITMAPINFOHEADER, DIB_RGB_COLORS, DeleteObject, GetDC, GetDIBits, GetObjectW, HBITMAP, ReleaseDC};
use windows::Win32::System::Com::CoTaskMemFree;
use windows::Win32::System::Threading::{OpenProcess, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION, QueryFullProcessImageNameW};
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{BOOL, HSTRING, PWSTR, w};

use super::gfx::Pixels;

fn in_apps_folder(id: &str) -> Option<IShellItem> {
    unsafe { SHCreateItemFromParsingName(&HSTRING::from(format!("shell:AppsFolder\\{id}")), None).ok() }
}

/// The name in the Start menu of an app, by Windows' id for it.
pub fn app_name(id: &str) -> Option<String> {
    unsafe {
        let name = in_apps_folder(id)?.GetDisplayName(SIGDN_NORMALDISPLAY).ok()?;
        let text = name.to_string().ok();
        CoTaskMemFree(Some(name.0.cast()));
        text.filter(|t| !t.is_empty())
    }
}

pub fn app_icon(id: &str, size: i32) -> Option<Pixels> {
    picture(&in_apps_folder(id)?, size, SIIGBF_ICONONLY)
}

/// A file's own preview, or its icon when it has none.
pub fn file_picture(path: &str, size: i32, icon_only: bool) -> Option<Pixels> {
    let item: IShellItem = unsafe { SHCreateItemFromParsingName(&HSTRING::from(path), None).ok()? };
    picture(&item, size, if icon_only { SIIGBF_ICONONLY } else { SIIGBF_RESIZETOFIT })
}

fn picture(item: &IShellItem, size: i32, how: SIIGBF) -> Option<Pixels> {
    use windows::core::Interface;
    unsafe {
        let b = item.cast::<IShellItemImageFactory>().ok()?.GetImage(SIZE { cx: size, cy: size }, how).ok()?;
        let p = pixels(b);
        let _ = DeleteObject(b.into());
        p
    }
}

/// Copies a GDI picture out, keeping its see-through parts.
pub fn pixels(b: HBITMAP) -> Option<Pixels> {
    unsafe {
        let mut about = BITMAP::default();
        if GetObjectW(b.into(), size_of::<BITMAP>() as i32, Some((&raw mut about).cast())) == 0 {
            return None;
        }
        let (w, h) = (about.bmWidth, about.bmHeight.abs());
        let mut info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER { biSize: size_of::<BITMAPINFOHEADER>() as u32, biWidth: w, biHeight: -h, biPlanes: 1, biBitCount: 32, ..Default::default() },
            ..Default::default()
        };
        let mut data = vec![0u8; (w * h * 4) as usize];
        let dc = GetDC(None);
        let lines = GetDIBits(dc, b, 0, h as u32, Some(data.as_mut_ptr().cast()), &mut info, DIB_RGB_COLORS);
        ReleaseDC(None, dc);
        if lines == 0 {
            return None;
        }
        // Old icons have no transparency at all and come back fully see-through.
        if data.iter().skip(3).step_by(4).all(|a| *a == 0) {
            data.iter_mut().skip(3).step_by(4).for_each(|a| *a = 255);
        }
        Some(Pixels { w: w as u32, h: h as u32, data: Arc::new(data) })
    }
}

/// The full path of the program a window belongs to.
pub fn program_of(hwnd: HWND) -> Option<String> {
    unsafe {
        let mut id = 0;
        GetWindowThreadProcessId(hwnd, Some(&mut id));
        let p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, id).ok()?;
        let mut text = [0u16; 1024];
        let mut n = text.len() as u32;
        let ok = QueryFullProcessImageNameW(p, PROCESS_NAME_WIN32, PWSTR(text.as_mut_ptr()), &mut n).is_ok();
        let _ = CloseHandle(p);
        ok.then(|| String::from_utf16_lossy(&text[..n as usize]))
    }
}

pub fn file_name(path: &str) -> &str {
    path.rsplit(['\\', '/']).next().unwrap_or(path)
}

/// Brings a player to the front: its open window, or else the app itself.
pub fn bring_up(id: &str) {
    struct Find {
        exe: String,
        found: HWND,
    }
    unsafe extern "system" fn check(hwnd: HWND, l: LPARAM) -> BOOL {
        let find = unsafe { &mut *(l.0 as *mut Find) };
        let real = unsafe { IsWindowVisible(hwnd).as_bool() && GetWindowTextLengthW(hwnd) > 0 };
        if real && program_of(hwnd).is_some_and(|p| file_name(&p).to_lowercase() == find.exe) {
            find.found = hwnd;
            return false.into();
        }
        true.into()
    }
    let exe = id.to_lowercase();
    let exe = if exe.ends_with(".exe") { exe } else { format!("{exe}.exe") };
    let mut find = Find { exe, found: HWND::default() };
    unsafe {
        let _ = EnumWindows(Some(check), LPARAM(&raw mut find as isize));
        if !find.found.is_invalid() {
            if IsIconic(find.found).as_bool() {
                let _ = ShowWindow(find.found, SW_RESTORE);
            }
            let _ = SetForegroundWindow(find.found);
        } else {
            open(&format!("shell:AppsFolder\\{id}"));
        }
    }
}

/// Opens a file, folder or web address the way a double click would.
pub fn open(what: &str) {
    unsafe {
        ShellExecuteW(None, w!("open"), &HSTRING::from(what), None, None, SW_SHOWNORMAL);
    }
}
