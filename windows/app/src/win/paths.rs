//! Where Veylit keeps its things, and a small log for when something goes wrong.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

static HOME: OnceLock<PathBuf> = OnceLock::new();

/// `%LOCALAPPDATA%\Veylit`, or the folder given with `--profile`.
pub fn home() -> &'static Path {
    HOME.get_or_init(|| {
        let args: Vec<String> = std::env::args().collect();
        let asked = args.iter().position(|a| a == "--profile").and_then(|i| args.get(i + 1));
        let dir = match asked {
            Some(d) => PathBuf::from(d),
            None => std::env::var_os("LOCALAPPDATA").map(PathBuf::from).unwrap_or_else(std::env::temp_dir).join("Veylit"),
        };
        let _ = std::fs::create_dir_all(&dir);
        dir
    })
}

/// Adds a line to the log. Never what was copied, typed or played.
pub fn log(line: &str) {
    let path = home().join("veylit.log");
    if std::fs::metadata(&path).is_ok_and(|m| m.len() > 512 * 1024) {
        let _ = std::fs::rename(&path, home().join("veylit.old.log"));
    }
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(path) {
        let _ = writeln!(f, "{:>9.3} {line}", super::clock());
    }
}

/// Notes a failure and carries on.
pub trait OrLog<T> {
    fn or_log(self, what: &str) -> Option<T>;
}
impl<T, E: std::fmt::Display> OrLog<T> for std::result::Result<T, E> {
    fn or_log(self, what: &str) -> Option<T> {
        self.map_err(|e| log(&format!("{what}: {e}"))).ok()
    }
}
