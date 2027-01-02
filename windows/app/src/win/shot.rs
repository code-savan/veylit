//! `--shot <folder>`: for GitHub's Windows machine, and anyone checking a build. Puts a colourful
//! picture behind the island, walks through its states with a real pointer, saves what the screen
//! shows, and quits. Never runs unless asked for.

use std::path::{Path, PathBuf};
use std::time::Duration;

use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::Graphics::Imaging::*;
use windows::Win32::System::Com::{CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx};
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{HSTRING, Result};

use super::paths::{OrLog, log};
use super::queue::send;
use super::window::{Display, Window};

pub fn asked() -> Option<PathBuf> {
    let args: Vec<String> = std::env::args().collect();
    let i = args.iter().position(|a| a == "--shot")?;
    Some(PathBuf::from(args.get(i + 1)?))
}

/// Saves part of the screen as a PNG, exactly as a person would see it.
pub fn save_screen(area: RECT, to: &Path) -> Result<()> {
    let (w, h) = (area.right - area.left, area.bottom - area.top);
    unsafe {
        let screen = GetDC(None);
        let memory = CreateCompatibleDC(Some(screen));
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER { biSize: size_of::<BITMAPINFOHEADER>() as u32, biWidth: w, biHeight: -h, biPlanes: 1, biBitCount: 32, ..Default::default() },
            ..Default::default()
        };
        let mut bits = std::ptr::null_mut();
        let bitmap = CreateDIBSection(None, &info, DIB_RGB_COLORS, &mut bits, None, 0)?;
        let old = SelectObject(memory, bitmap.into());
        let copied = BitBlt(memory, 0, 0, w, h, Some(screen), area.left, area.top, SRCCOPY | CAPTUREBLT);
        let mut pixels = std::slice::from_raw_parts(bits as *const u8, (w * h * 4) as usize).to_vec();
        SelectObject(memory, old);
        let _ = DeleteObject(bitmap.into());
        let _ = DeleteDC(memory);
        ReleaseDC(None, screen);
        copied?;
        for p in pixels.chunks_exact_mut(4) {
            p[3] = 255;
        }
        save_png(&pixels, w as u32, h as u32, to)
    }
}

pub fn save_png(bgra: &[u8], w: u32, h: u32, to: &Path) -> Result<()> {
    unsafe {
        let wic: IWICImagingFactory = CoCreateInstance(&CLSID_WICImagingFactory, None, CLSCTX_INPROC_SERVER)?;
        let stream = wic.CreateStream()?;
        stream.InitializeFromFilename(&HSTRING::from(to), GENERIC_WRITE.0)?;
        let encoder = wic.CreateEncoder(&GUID_ContainerFormatPng, std::ptr::null())?;
        encoder.Initialize(&stream, WICBitmapEncoderNoCache)?;
        let mut frame = None;
        encoder.CreateNewFrame(&mut frame, std::ptr::null_mut())?;
        let frame = frame.ok_or_else(windows::core::Error::empty)?;
        frame.Initialize(None)?;
        frame.SetSize(w, h)?;
        let mut format = GUID_WICPixelFormat32bppBGRA;
        frame.SetPixelFormat(&mut format)?;
        frame.WritePixels(h, w * 4, bgra)?;
        frame.Commit()?;
        encoder.Commit()
    }
}

/// A busy, colourful page, so see-through and blur are easy to judge.
fn backdrop(area: RECT) -> Result<Window> {
    let w = Window::new("Veylit test picture", WS_POPUP, WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, area, None, |hwnd, msg, _, _| {
        if msg != WM_PAINT {
            return None;
        }
        unsafe {
            let mut ps = PAINTSTRUCT::default();
            let dc = BeginPaint(hwnd, &mut ps);
            let mut r = RECT::default();
            let _ = GetClientRect(hwnd, &mut r);
            let steps = 64;
            for i in 0..steps {
                let t = i as f32 / steps as f32;
                let c = |a: f32, b: f32| ((a + (b - a) * t) * 255.0) as u32;
                let brush = CreateSolidBrush(COLORREF(c(0.98, 0.20) | c(0.55, 0.42) << 8 | c(0.35, 0.95) << 16));
                let band = RECT { left: r.right * i / steps, right: r.right * (i + 1) / steps, ..r };
                FillRect(dc, &band, brush);
                let _ = DeleteObject(brush.into());
            }
            SetBkMode(dc, TRANSPARENT);
            SetTextColor(dc, COLORREF(0xFFFFFF));
            for y in 0..24 {
                let line: Vec<u16> = "The quick brown fox jumps over the lazy dog and keeps running past the window. ".repeat(3).encode_utf16().collect();
                let _ = TextOutW(dc, 12, 6 + y * 22, &line);
            }
            let _ = EndPaint(hwnd, &ps);
        }
        Some(LRESULT(0))
    })?;
    w.show(true);
    Ok(w)
}

fn move_pointer(x: i32, y: i32, flags: MOUSE_EVENT_FLAGS) {
    unsafe {
        let (w, h) = (GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN));
        let mi = MOUSEINPUT { dx: (x * 65535 + w / 2) / (w - 1), dy: (y * 65535 + h / 2) / (h - 1), dwFlags: MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_MOVE | flags, ..Default::default() };
        let input = INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi } };
        if SendInput(&[input], size_of::<INPUT>() as i32) != 1 {
            log("the test pointer did not move");
        }
    }
}

fn rest(ms: u64) {
    std::thread::sleep(Duration::from_millis(ms));
}

/// Runs the walk on its own thread, so the app itself behaves exactly as it always does.
pub fn begin(dir: PathBuf) {
    let _ = std::fs::create_dir_all(&dir);
    let Some(d) = Display::primary() else { return };
    let picture = backdrop(d.area).or_log("test picture");
    if let Some(p) = picture {
        std::mem::forget(p);
    }
    std::thread::spawn(move || {
        unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        }
        let mid = (d.area.left + d.area.right) / 2;
        let k = |v: f32| (v * d.scale) as i32;
        let near = RECT { left: mid - k(360.0), right: mid + k(360.0), top: d.area.top, bottom: d.area.top + k(300.0) };
        let shot = |name: &str| {
            save_screen(near, &dir.join(format!("{name}.png"))).or_log(name);
        };
        log(&format!("display {}x{} at {}%", d.area.right - d.area.left, d.area.bottom - d.area.top, (d.scale * 100.0) as i32));
        move_pointer(mid, d.area.top + k(500.0), MOUSE_EVENT_FLAGS(0));
        rest(1200);
        shot("1-closed");
        move_pointer(mid, d.area.top + k(20.0), MOUSE_EVENT_FLAGS(0));
        for (i, ms) in [150, 40, 40, 40, 60, 100].into_iter().enumerate() {
            rest(ms);
            shot(&format!("2-opening-{i}"));
        }
        rest(1000);
        shot("3-open");
        move_pointer(mid, d.area.top + k(500.0), MOUSE_EVENT_FLAGS(0));
        rest(1200);
        shot("4-closed-again");
        send(|app| {
            log(&format!("finished, island is {:?}", app.islands.first().map(|i| i.state.mode)));
            unsafe { PostQuitMessage(0) }
        });
    });
}
