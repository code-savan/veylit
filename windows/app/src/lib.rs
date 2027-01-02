//! Veylit for Windows. The logic lives in `veylit-core`; this crate puts it on the screen.

#[cfg(windows)]
mod win;

/// Runs the app until the user quits it.
#[cfg(windows)]
pub fn run() -> i32 {
    win::run()
}

#[cfg(not(windows))]
pub fn run() -> i32 {
    eprintln!("Veylit for Windows only runs on Windows. Its logic is tested with `cargo test`.");
    1
}
