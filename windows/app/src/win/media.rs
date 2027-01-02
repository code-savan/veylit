//! What is playing, from Windows' own media controls. One thread owns all of it and sleeps until
//! a player says something changed.

use std::hash::{DefaultHasher, Hash, Hasher};
use std::sync::mpsc::{Receiver, Sender, channel};

use veylit_core::color::{Color, cover_colors};
use veylit_core::scene::ImageKey;
use veylit_core::world::{Media, player_name};
use windows::Foundation::TypedEventHandler;
use windows::Media::Control::{
    GlobalSystemMediaTransportControlsSession as Session, GlobalSystemMediaTransportControlsSessionManager as Manager,
    GlobalSystemMediaTransportControlsSessionPlaybackStatus as Status,
};
use windows::Storage::Streams::IRandomAccessStreamReference;
use windows::Win32::System::Com::{COINIT_MULTITHREADED, CoInitializeEx, CoUninitialize, IStream, STATFLAG_NONAME, STATSTG, STREAM_SEEK_SET};
use windows::Win32::System::SystemInformation::GetSystemTimePreciseAsFileTime;
use windows::Win32::System::WinRT::CreateStreamOverRandomAccessStream;
use windows::core::Result;

use super::gfx::Pixels;
use super::paths::{OrLog, log};
use super::queue::send;

pub enum Ask {
    /// The list of players changed.
    Players,
    /// Something about this player changed.
    Changed,
    PlayPause(String),
    Next(String),
    Previous(String),
    /// Seconds into the song.
    Seek(String, f64),
    Stop,
}

/// Runs until dropped.
pub struct Players(Sender<Ask>);

impl Players {
    pub fn start() -> Self {
        let (to, from) = channel();
        let own = to.clone();
        std::thread::Builder::new()
            .name("media".into())
            .stack_size(256 * 1024)
            .spawn(move || unsafe {
                if CoInitializeEx(None, COINIT_MULTITHREADED).is_ok() {
                    watch(own, from).or_log("media controls");
                    CoUninitialize();
                }
            })
            .or_log("media thread");
        Self(to)
    }
    pub fn ask(&self, what: Ask) {
        let _ = self.0.send(what);
    }
}

impl Drop for Players {
    fn drop(&mut self) {
        self.ask(Ask::Stop);
    }
}

struct Followed {
    id: String,
    name: String,
    session: Session,
    tokens: [i64; 3],
    /// The song the cover belongs to, so the same picture is never decoded twice.
    cover_for: u64,
    cover: Option<u64>,
    colors: Option<[Color; 2]>,
}

impl Drop for Followed {
    fn drop(&mut self) {
        let _ = self.session.RemoveMediaPropertiesChanged(self.tokens[0]);
        let _ = self.session.RemovePlaybackInfoChanged(self.tokens[1]);
        let _ = self.session.RemoveTimelinePropertiesChanged(self.tokens[2]);
    }
}

fn watch(own: Sender<Ask>, from: Receiver<Ask>) -> Result<()> {
    let manager = Manager::RequestAsync()?.join()?;
    let tell = own.clone();
    let token = manager.SessionsChanged(&TypedEventHandler::new(move |_, _| {
        let _ = tell.send(Ask::Players);
        Ok(())
    }))?;
    let mut all: Vec<Followed> = vec![];
    let _ = own.send(Ask::Players);
    'life: while let Ok(first) = from.recv() {
        // Players report in bursts, so take everything that is waiting and answer once.
        let mut list = false;
        let mut look = false;
        for ask in std::iter::once(first).chain(from.try_iter()) {
            let of = |id: &str| all.iter().find(|f| f.id == id).map(|f| &f.session);
            match ask {
                Ask::Stop => break 'life,
                Ask::Players => list = true,
                Ask::Changed => look = true,
                Ask::PlayPause(id) => drop(of(&id).map(|s| s.TryTogglePlayPauseAsync())),
                Ask::Next(id) => drop(of(&id).map(|s| s.TrySkipNextAsync())),
                Ask::Previous(id) => drop(of(&id).map(|s| s.TrySkipPreviousAsync())),
                Ask::Seek(id, seconds) => drop(of(&id).map(|s| s.TryChangePlaybackPositionAsync((seconds * 1e7) as i64))),
            }
        }
        if list {
            follow(&manager, &mut all, &own).or_log("players");
        }
        if list || look {
            let media: Vec<Media> = all.iter_mut().filter_map(|f| f.read().ok()).collect();
            send(move |app| app.media_changed(media));
        }
    }
    let _ = manager.RemoveSessionsChanged(token);
    Ok(())
}

fn follow(manager: &Manager, all: &mut Vec<Followed>, own: &Sender<Ask>) -> Result<()> {
    let sessions: Vec<Session> = manager.GetSessions()?.into_iter().collect();
    let ids: Vec<String> = sessions.iter().map(|s| s.SourceAppUserModelId().unwrap_or_default().to_string_lossy()).collect();
    // A player that restarted has a new session under the same name, so start afresh.
    let mut old: Vec<Followed> = std::mem::take(all);
    for (session, id) in sessions.into_iter().zip(ids) {
        if let Some(at) = old.iter().position(|f| f.session == session) {
            all.push(old.swap_remove(at));
            continue;
        }
        let tell = || {
            let own = own.clone();
            move || drop(own.send(Ask::Changed))
        };
        let (a, b, c) = (tell(), tell(), tell());
        let tokens = [
            session.MediaPropertiesChanged(&TypedEventHandler::new(move |_, _| {
                a();
                Ok(())
            }))?,
            session.PlaybackInfoChanged(&TypedEventHandler::new(move |_, _| {
                b();
                Ok(())
            }))?,
            session.TimelinePropertiesChanged(&TypedEventHandler::new(move |_, _| {
                c();
                Ok(())
            }))?,
        ];
        let name = super::shell::app_name(&id).unwrap_or_else(|| player_name(&id));
        if let Some(icon) = super::shell::app_icon(&id, 64) {
            let key = ImageKey::App(id.clone());
            send(move |app| app.gfx.put_image(key, icon));
        }
        all.push(Followed { id, name, session, tokens, cover_for: 0, cover: None, colors: None });
    }
    Ok(())
}

impl Followed {
    fn read(&mut self) -> Result<Media> {
        let s = &self.session;
        let about = s.TryGetMediaPropertiesAsync()?.join()?;
        let title = about.Title().unwrap_or_default().to_string_lossy();
        let artist = about.Artist().ok().filter(|a| !a.is_empty()).or(about.AlbumArtist().ok()).unwrap_or_default().to_string_lossy();
        let info = s.GetPlaybackInfo()?;
        let can = info.Controls()?;
        let line = s.GetTimelineProperties()?;
        let seconds = |t: windows::Foundation::TimeSpan| t.duration as f64 / 1e7;
        let start = line.StartTime().map(seconds).unwrap_or(0.0);

        // The cover often arrives a moment after the title, so its size is part of what we compare.
        let picture = about.Thumbnail().ok().and_then(|t| open(&t).or_log("cover"));
        let mut h = DefaultHasher::new();
        (&title, &artist, picture.as_ref().map(|p| p.1)).hash(&mut h);
        let wanted = h.finish();
        if wanted != self.cover_for {
            self.cover_for = wanted;
            let pixels = picture.and_then(|(stream, _)| super::pictures::decode(&stream, 360, true).or_log("cover picture"));
            self.colors = pixels.as_ref().map(|p| cover_colors(&p.data));
            self.cover = pixels.map(|p| {
                let mut h = DefaultHasher::new();
                p.data.hash(&mut h);
                let id = h.finish();
                put(ImageKey::Cover(id), p);
                id
            });
        }

        Ok(Media {
            id: self.id.clone(),
            app: self.name.clone(),
            icon: Some(ImageKey::App(self.id.clone())),
            title,
            artist,
            cover: self.cover,
            colors: self.colors,
            playing: info.PlaybackStatus()? == Status::Playing,
            position: line.Position().map(seconds).unwrap_or(0.0) - start,
            at: super::clock() - line.LastUpdatedTime().map(|t| age(t.universal_time)).unwrap_or(0.0),
            length: line.EndTime().map(seconds).unwrap_or(0.0) - start,
            rate: info.PlaybackRate().and_then(|r| r.Value()).unwrap_or(1.0),
            can_next: can.IsNextEnabled().unwrap_or(false),
            can_previous: can.IsPreviousEnabled().unwrap_or(false),
            can_seek: can.IsPlaybackPositionEnabled().unwrap_or(false),
        })
    }
}

fn put(key: ImageKey, pixels: Pixels) {
    send(move |app| app.gfx.put_image(key, pixels));
}

fn open(from: &IRandomAccessStreamReference) -> Result<(IStream, u64)> {
    unsafe {
        let stream: IStream = CreateStreamOverRandomAccessStream(&from.OpenReadAsync()?.join()?)?;
        let mut about = STATSTG::default();
        stream.Stat(&mut about, STATFLAG_NONAME)?;
        stream.Seek(0, STREAM_SEEK_SET, None)?;
        Ok((stream, about.cbSize))
    }
}

/// Seconds since a Windows time. Some players never fill it in; then it counts as now.
fn age(then: i64) -> f64 {
    let now = unsafe { GetSystemTimePreciseAsFileTime() };
    let now = (now.dwHighDateTime as i64) << 32 | now.dwLowDateTime as i64;
    let age = (now - then) as f64 / 1e7;
    if (0.0..6.0 * 3600.0).contains(&age) {
        age
    } else {
        if then != 0 {
            log("a player gave an odd time");
        }
        0.0
    }
}
