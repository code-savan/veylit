//! One island on one display: a window that only shows, and a nearly invisible one, exactly the
//! size of the island, that only listens. The showing window never takes a click, so everything
//! around the island stays usable, and no mouse hook is ever needed.

use std::cell::Cell;
use std::rc::Rc;

use veylit_core::color::Color;
use veylit_core::island::{Effect, Event, Island, Mode, Wake};
use veylit_core::motion::Tokens;
use veylit_core::scene::{Pointer, Scene};
use veylit_core::view::{self, Action};
use veylit_core::world::World;
use windows::Win32::Foundation::*;
use windows::Win32::UI::Controls::WM_MOUSELEAVE;
use windows::Win32::UI::Input::KeyboardAndMouse::{ReleaseCapture, SetCapture, TME_LEAVE, TRACKMOUSEEVENT, TrackMouseEvent};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::Result;

use super::gfx::Gfx;
use super::queue::then;
use super::stage::{Look, Shape, Stage};
use super::window::{Display, Window, xy};

/// Room for the island at its biggest, with its glow.
pub const ROOM_W: f32 = 720.0;
pub const ROOM_H: f32 = 420.0;
/// Gap between the screen's edge and a floating island.
const FLOAT: f32 = 8.0;

/// The one timer that redraws digits, and only while there are digits to redraw.
const TICK: usize = 9;

pub struct IslandWindow {
    pub display: Display,
    pub state: Island,
    pub pointer: Pointer,
    pub stage: Stage,
    scene: Scene<Action>,
    shown_mode: Option<Mode>,
    look: Look,
    _eyes: Window,
    hands: Window,
    hidden: bool,
    glowing: Option<[Color; 2]>,
}

fn timer_id(w: Wake) -> usize {
    match w {
        Wake::Open => 1,
        Wake::Close => 2,
        Wake::PeekEnd => 3,
    }
}

impl IslandWindow {
    pub fn new(gfx: &Gfx, index: usize, display: Display, look: Look) -> Result<Self> {
        let k = display.scale;
        let mid = (display.area.left + display.area.right) / 2;
        let half = (ROOM_W * k / 2.0).round() as i32;
        let room = RECT { left: mid - half, top: display.area.top, right: mid + half, bottom: display.area.top + (ROOM_H * k).round() as i32 };
        let quiet = WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_LAYERED;
        let layered = if std::env::args().any(|a| a == "--plain") { WINDOW_EX_STYLE(0) } else { WS_EX_LAYERED };
        let eyes = Window::new("Veylit", WS_POPUP, (quiet & !WS_EX_LAYERED) | layered | WS_EX_TRANSPARENT | WS_EX_NOREDIRECTIONBITMAP, room, None, |_, msg, _, _| match msg {
            WM_NCHITTEST => Some(LRESULT(HTTRANSPARENT as isize)),
            _ => None,
        })?;

        let inside = Rc::new(Cell::new(false));
        let hands = Window::new("Veylit island", WS_POPUP, quiet, RECT::default(), None, move |hwnd, msg, wp, lp| {
            let at = |down: Option<bool>| {
                let (x, y) = xy(lp);
                then(move |app| app.pointer(index, x, y, down));
                Some(LRESULT(0))
            };
            match msg {
                WM_MOUSEMOVE => {
                    if !inside.replace(true) {
                        let mut t = TRACKMOUSEEVENT { cbSize: size_of::<TRACKMOUSEEVENT>() as u32, dwFlags: TME_LEAVE, hwndTrack: hwnd, dwHoverTime: 0 };
                        unsafe {
                            let _ = TrackMouseEvent(&mut t);
                        }
                        then(move |app| app.island(index, Event::Enter));
                    }
                    at(None)
                }
                WM_MOUSELEAVE => {
                    inside.set(false);
                    then(move |app| {
                        app.pointer_gone(index);
                        app.island(index, Event::Leave);
                    });
                    Some(LRESULT(0))
                }
                WM_LBUTTONDOWN | WM_LBUTTONDBLCLK => {
                    // A slider keeps following the pointer past the island's edge.
                    unsafe { SetCapture(hwnd) };
                    at(Some(true))
                }
                WM_LBUTTONUP => {
                    unsafe {
                        let _ = ReleaseCapture();
                    }
                    at(Some(false))
                }
                WM_MOUSEACTIVATE => Some(LRESULT(MA_NOACTIVATE as isize)),
                WM_TIMER => {
                    unsafe {
                        let _ = KillTimer(Some(hwnd), wp.0);
                    }
                    if wp.0 == TICK {
                        then(move |app| app.time_passed(index));
                        return Some(LRESULT(0));
                    }
                    let wake = match wp.0 {
                        1 => Wake::Open,
                        2 => Wake::Close,
                        _ => Wake::PeekEnd,
                    };
                    then(move |app| app.island(index, Event::Woke(wake)));
                    Some(LRESULT(0))
                }
                _ => None,
            }
        })?;
        unsafe {
            // One step away from invisible: enough for Windows to send us the pointer.
            SetLayeredWindowAttributes(hands.0, COLORREF(0), 1, LWA_ALPHA)?;
        }
        let scene = view::closed(&World::default(), false);
        let start = Shape { w: scene.w, h: scene.h, r: scene.h / 2.0, top: if look.edge { 0.0 } else { FLOAT } };
        let stage = Stage::new(gfx, eyes.0, ROOM_W, k, look, start)?;
        eyes.show(true);
        hands.show(true);
        Ok(Self { display, state: Island::default(), pointer: Pointer::default(), stage, scene, shown_mode: None, look, _eyes: eyes, hands, hidden: false, glowing: None })
    }

    pub fn event(&mut self, event: Event) -> bool {
        let mut changed = false;
        for effect in self.state.on(event) {
            unsafe {
                match effect {
                    Effect::Arm(w, ms) => {
                        SetTimer(Some(self.hands.0), timer_id(w), ms, None);
                    }
                    Effect::Disarm(w) => {
                        let _ = KillTimer(Some(self.hands.0), timer_id(w));
                    }
                    Effect::Changed => changed = true,
                }
            }
        }
        changed
    }

    /// Asks to be laid out again after this many seconds, or never.
    pub fn tick_in(&self, seconds: Option<f64>) {
        unsafe {
            match seconds {
                Some(s) => drop(SetTimer(Some(self.hands.0), TICK, (s * 1000.0).ceil() as u32, None)),
                None => drop(KillTimer(Some(self.hands.0), TICK)),
            }
        }
    }

    /// Shows this scene, moving the island to fit it.
    pub fn show(&mut self, gfx: &Gfx, scene: Scene<Action>, swap: bool, t: &Tokens, clock: f64) -> Result<()> {
        let mode = self.state.mode;
        let fresh = swap || self.shown_mode != Some(mode);
        let top = if self.look.edge { 0.0 } else { FLOAT };
        let radius = match mode {
            Mode::Closed => scene.h / 2.0,
            Mode::Peek => view::PEEK_RADIUS.min(scene.h / 2.0),
            Mode::Open => view::OPEN_RADIUS,
        };
        self.stage.reshape(Shape { w: scene.w, h: scene.h, r: radius, top }, t, clock)?;
        self.stage.present(gfx, &scene, fresh, t, clock)?;
        self.scene = scene;
        self.shown_mode = Some(mode);
        self.fit_hands();
        Ok(())
    }

    /// The listening window covers the island and the gap above it, so the screen's very edge works too.
    fn fit_hands(&self) {
        let k = self.display.scale;
        let mid = (self.display.area.left + self.display.area.right) as f32 / 2.0;
        let (w, h) = (self.scene.w * k, (self.scene.h + if self.look.edge { 0.0 } else { FLOAT }) * k);
        let top = self.display.area.top;
        self.hands.place(RECT { left: (mid - w / 2.0) as i32, top, right: (mid + w / 2.0) as i32, bottom: top + h.ceil() as i32 });
    }

    /// From a pixel in the listening window to a point in the scene.
    pub fn to_scene(&self, x: i32, y: i32) -> (f32, f32) {
        let k = self.display.scale;
        (x as f32 / k, y as f32 / k - if self.look.edge { 0.0 } else { FLOAT })
    }

    pub fn scene(&self) -> &Scene<Action> {
        &self.scene
    }

    /// Lights the island's edge in the cover's colours.
    pub fn glow(&mut self, gfx: &Gfx, colors: Option<[Color; 2]>) -> Result<()> {
        if self.glowing == colors {
            return Ok(());
        }
        self.glowing = colors;
        self.stage.set_glow(gfx, colors)
    }

    pub fn hide(&mut self, yes: bool) {
        if self.hidden != yes {
            self.hidden = yes;
            self.hands.show(!yes);
            self._eyes.show(!yes);
            if !yes {
                self.raise();
            }
        }
    }

    pub fn raise(&self) {
        self._eyes.to_top();
        self.hands.to_top();
    }
}
