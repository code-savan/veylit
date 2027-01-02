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

use veylit_core::scene::ImageKey;
use veylit_core::view::Action;
use veylit_core::world::{Peek, Tab};
use windows::Foundation::{TimeSpan, TypedEventHandler};
use windows::Media::{MediaPlaybackStatus, MediaPlaybackType, SystemMediaTransportControls, SystemMediaTransportControlsTimelineProperties};
use windows::Win32::System::WinRT::ISystemMediaTransportControlsInterop;

use super::gfx::Pixels;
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
        for p in pixels.as_chunks_mut::<4>().0 {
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

/// A made-up record cover, so no one else's picture is ever needed.
pub fn sample_cover() -> Pixels {
    let n = 300u32;
    let mut data = Vec::with_capacity((n * n * 4) as usize);
    for y in 0..n {
        for x in 0..n {
            let (u, v) = (x as f32 / n as f32, y as f32 / n as f32);
            let sun = (1.0 - ((u - 0.62).hypot(v - 0.42) * 4.2)).clamp(0.0, 1.0).powf(0.35);
            let c = |a: f32, b: f32, s: f32| ((((a + (b - a) * v) * (1.0 - sun)) + s * sun) * 255.0) as u8;
            data.extend([c(0.62, 1.0, 0.55), c(0.16, 0.36, 0.72), c(0.88, 0.22, 1.0), 255]);
        }
    }
    Pixels { w: n, h: n, data: std::sync::Arc::new(data) }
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
    let Some(picture) = backdrop(d.area).or_log("test picture") else { return };
    let player = picture.0.0 as isize;
    std::mem::forget(picture);
    std::thread::spawn(move || {
        unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        }
        let mid = (d.area.left + d.area.right) / 2;
        let k = |v: f32| (v * d.scale) as i32;
        let near = RECT { left: mid - k(360.0), right: mid + k(360.0), top: d.area.top, bottom: d.area.top + k(300.0) };
        // Lit pixels tell how wide the island really is at that moment, which checks the springs.
        let shot = |name: &str| {
            let before = super::clock();
            save_screen(near, &dir.join(format!("{name}.png"))).or_log(name);
            log(&format!("{name} taken in {:.0} ms", (super::clock() - before) * 1000.0));
        };
        let over = |x: f32, y: f32| move_pointer(mid + k(x), d.area.top + k(y), MOUSE_EVENT_FLAGS(0));
        log(&format!("display {}x{} at {}%", d.area.right - d.area.left, d.area.bottom - d.area.top, (d.scale * 100.0) as i32));
        over(0.0, 500.0);
        rest(900);
        shot("01-closed-empty");
        over(0.0, 20.0);
        rest(170);
        for i in 0..4 {
            shot(&format!("02-opening-{i}"));
            rest(50);
        }
        rest(900);
        shot("03-open-empty");
        over(0.0, 500.0);
        rest(1200);
        send(|app| {
            app.world = veylit_core::view::sample(super::clock());
            app.gfx.put_image(ImageKey::Cover(1), sample_cover());
            app.refresh_all();
        });
        rest(700);
        shot("04-closed-full");
        over(0.0, 20.0);
        rest(1300);
        shot("05-music");
        for (n, tab) in [(6, Tab::Timers), (7, Tab::Shelf), (8, Tab::Devices)] {
            send(move |app| app.show_tab(tab));
            rest(800);
            shot(&format!("{n:02}-{tab:?}").to_lowercase());
        }
        over(0.0, 500.0);
        rest(1200);
        for (n, name, what) in [(9, "volume", Peek::Volume), (10, "track", Peek::Track), (11, "battery", Peek::Battery)] {
            send(move |app| app.say(what, 1500));
            rest(900);
            shot(&format!("{n:02}-peek-{name}"));
        }
        // From here on everything is real: a song from a pretend player, real clicks, real keys.
        send(move |app| {
            app.get_real();
            play_song(HWND(player as _)).or_log("pretend player");
        });
        rest(1300);
        shot("12-real-track");
        over(0.0, 20.0);
        rest(1300);
        shot("13-real-music");
        tell_world();
        let click = |what: Action| {
            let (to, from) = std::sync::mpsc::channel();
            send(move |app| {
                let scene = app.islands.first().map(|i| i.scene());
                let at = scene.and_then(|s| s.hits.iter().find(|h| h.action == what).map(|h| (h.rect.x + h.rect.w / 2.0 - s.w / 2.0, h.rect.y + h.rect.h / 2.0)));
                let _ = to.send(at);
            });
            let Ok(Some((x, y))) = from.recv_timeout(Duration::from_secs(2)) else { return log("nothing to click") };
            over(x, y);
            rest(120);
            press(MOUSEEVENTF_LEFTDOWN);
            rest(60);
            press(MOUSEEVENTF_LEFTUP);
        };
        click(Action::PlayPause);
        rest(900);
        shot("14-real-paused");
        click(Action::Tab(Tab::Timers));
        rest(700);
        click(Action::TimerStart(60));
        rest(700);
        shot("15-real-timer");
        click(Action::Menu);
        rest(900);
        save_screen(d.area, &dir.join("16-menu.png")).or_log("menu");
        tap(&[VK_ESCAPE]);
        rest(300);
        over(0.0, 500.0);
        rest(1300);
        tap(&[VK_CONTROL, VK_MENU, VIRTUAL_KEY(b'I' as u16)]);
        rest(900);
        shot("17-by-keyboard");
        tell_world();
        send(|app| {
            log(&format!("finished, island is {:?}", app.islands.first().map(|i| i.state.mode)));
            unsafe { PostQuitMessage(0) }
        });
    });
}

/// Writes down what the app knows about this computer.
fn tell_world() {
    send(|app| {
        let w = &app.world;
        let media: Vec<_> = w.media.iter().map(|m| format!("{} / {} by {}, playing {}, {:.0} of {:.0} s", m.app, m.title, m.artist, m.playing, m.elapsed(super::clock()), m.length)).collect();
        log(&format!("media {media:?}"));
        log(&format!("audio {:?}, brightness {:?}, battery {:?}, devices {}", w.audio, w.brightness, w.battery, w.devices.len()));
    });
}

/// Tells Windows a song is playing, the way a music app does.
fn play_song(window: HWND) -> Result<()> {
    let interop: ISystemMediaTransportControlsInterop = windows::core::factory::<SystemMediaTransportControls, _>()?;
    let player: SystemMediaTransportControls = unsafe { interop.GetForWindow(window)? };
    player.SetIsEnabled(true)?;
    player.SetIsPlayEnabled(true)?;
    player.SetIsPauseEnabled(true)?;
    player.SetIsNextEnabled(true)?;
    player.ButtonPressed(&TypedEventHandler::new(|from: windows::core::Ref<SystemMediaTransportControls>, what: windows::core::Ref<windows::Media::SystemMediaTransportControlsButtonPressedEventArgs>| {
        let (from, what) = (from.ok()?, what.ok()?.Button()?);
        log(&format!("the player was asked for button {}", what.0));
        let play = what == windows::Media::SystemMediaTransportControlsButton::Play;
        from.SetPlaybackStatus(if play { MediaPlaybackStatus::Playing } else { MediaPlaybackStatus::Paused })
    }))?;
    let shown = player.DisplayUpdater()?;
    shown.SetType(MediaPlaybackType::Music)?;
    shown.MusicProperties()?.SetTitle(&"Harbour Lights".into())?;
    shown.MusicProperties()?.SetArtist(&"Test Player".into())?;
    shown.Update()?;
    let seconds = |s: i64| TimeSpan { duration: s * 10_000_000 };
    let line = SystemMediaTransportControlsTimelineProperties::new()?;
    line.SetEndTime(seconds(200))?;
    line.SetMaxSeekTime(seconds(200))?;
    line.SetPosition(seconds(42))?;
    player.UpdateTimelineProperties(&line)?;
    player.SetPlaybackStatus(MediaPlaybackStatus::Playing)?;
    std::mem::forget(player);
    Ok(())
}

fn press(what: MOUSE_EVENT_FLAGS) {
    let input = INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi: MOUSEINPUT { dwFlags: what, ..Default::default() } } };
    unsafe { SendInput(&[input], size_of::<INPUT>() as i32) };
}

/// Presses keys together, and lets go in the other order.
fn tap(keys: &[VIRTUAL_KEY]) {
    let key = |k: VIRTUAL_KEY, up: bool| {
        let flags = if up { KEYEVENTF_KEYUP } else { KEYBD_EVENT_FLAGS(0) };
        INPUT { r#type: INPUT_KEYBOARD, Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: k, dwFlags: flags, ..Default::default() } } }
    };
    let all: Vec<INPUT> = keys.iter().map(|k| key(*k, false)).chain(keys.iter().rev().map(|k| key(*k, true))).collect();
    unsafe { SendInput(&all, size_of::<INPUT>() as i32) };
}
