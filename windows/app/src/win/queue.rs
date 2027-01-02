//! Everything that happens to the app happens here, one thing at a time, on one thread.
//!
//! Windows calls window procedures whenever it likes, even in the middle of our own calls.
//! So nothing touches the app directly: it goes in this queue, and the queue runs it when the
//! app is free. Other threads (sound, media) post into the same queue.

use std::cell::{Cell, RefCell};
use std::collections::VecDeque;
use std::sync::atomic::{AtomicIsize, Ordering};

use windows::Win32::Foundation::{HWND, LPARAM, WPARAM};
use windows::Win32::UI::WindowsAndMessaging::{PostMessageW, WM_APP};

use super::app::App;

type Job = Box<dyn FnOnce(&mut App)>;

thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
    static JOBS: RefCell<VecDeque<Job>> = const { RefCell::new(VecDeque::new()) };
    static BUSY: Cell<bool> = const { Cell::new(false) };
}
static HUB: AtomicIsize = AtomicIsize::new(0);
pub const WM_JOB: u32 = WM_APP + 1;

pub fn install(app: App, hub: HWND) {
    HUB.store(hub.0 as isize, Ordering::Release);
    APP.with(|a| *a.borrow_mut() = Some(app));
}

/// Ends the app and lets go of everything it holds.
pub fn uninstall() {
    HUB.store(0, Ordering::Release);
    let app = APP.with(|a| a.borrow_mut().take());
    drop(app);
}

/// Runs this as soon as the app is free. Only from the app's own thread.
pub fn then(job: impl FnOnce(&mut App) + 'static) {
    JOBS.with(|j| j.borrow_mut().push_back(Box::new(job)));
    drain();
}

pub fn drain() {
    if BUSY.with(|b| b.replace(true)) {
        return;
    }
    while let Some(job) = JOBS.with(|j| j.borrow_mut().pop_front()) {
        APP.with(|a| {
            if let Some(app) = a.borrow_mut().as_mut() {
                job(app);
            }
        });
    }
    BUSY.with(|b| b.set(false));
}

struct Sent(Box<dyn FnOnce(&mut App) + Send>);

/// Runs this on the app's thread. Safe from any thread.
pub fn send(job: impl FnOnce(&mut App) + Send + 'static) {
    let hub = HUB.load(Ordering::Acquire);
    if hub == 0 {
        return;
    }
    let raw = Box::into_raw(Box::new(Sent(Box::new(job))));
    unsafe {
        if PostMessageW(Some(HWND(hub as _)), WM_JOB, WPARAM(0), LPARAM(raw as isize)).is_err() {
            drop(Box::from_raw(raw));
        }
    }
}

/// The hub window got a job from `send`.
pub fn received(l: LPARAM) {
    let sent = unsafe { Box::from_raw(l.0 as *mut Sent) };
    then(move |app| (sent.0)(app));
}
