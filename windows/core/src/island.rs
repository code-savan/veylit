//! When the island opens, peeks and closes. Pure decisions: the app tells it what happened
//! and it answers with which single timers to start or stop. Nothing is ever polled.

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum Mode {
    #[default]
    Closed,
    /// A short message: volume, a new song, headphones connected.
    Peek,
    Open,
}

/// The island's one-shot timers.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Wake {
    Open,
    Close,
    PeekEnd,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Event {
    Enter,
    Leave,
    Click,
    /// Something is being dragged over the island.
    DragIn,
    DragOut,
    /// Show a short message for this many milliseconds.
    Peek(u32),
    /// The keyboard shortcut, or the tray icon.
    Toggle,
    Pin(bool),
    /// A menu or dialog of ours is open; stay open underneath it.
    Hold(bool),
    Woke(Wake),
    /// Escape, or a click somewhere else.
    Dismiss,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Effect {
    Arm(Wake, u32),
    Disarm(Wake),
    /// The mode changed: lay out again.
    Changed,
}

/// A moment's rest before opening, so a pointer passing by doesn't set it off.
pub const OPEN_AFTER: u32 = 110;
/// Long enough to slip off the edge and come back.
pub const CLOSE_AFTER: u32 = 260;

#[derive(Clone, Debug, Default)]
pub struct Island {
    pub mode: Mode,
    pub hovered: bool,
    pub pinned: bool,
    held: bool,
    /// Opened by keyboard: stays until dismissed or the pointer has come and gone.
    called: bool,
    pub open_on_click: bool,
}

impl Island {
    fn go(&mut self, mode: Mode, out: &mut Vec<Effect>) {
        if self.mode != mode {
            self.mode = mode;
            out.push(Effect::Changed);
        }
        if mode != Mode::Open {
            self.called = false;
        }
    }

    fn may_close(&self) -> bool {
        !self.hovered && !self.pinned && !self.held && !self.called
    }

    pub fn on(&mut self, event: Event) -> Vec<Effect> {
        use Effect::*;
        let mut out = vec![];
        match event {
            Event::Enter => {
                self.hovered = true;
                self.called = false;
                out.push(Disarm(Wake::Close));
                if self.mode == Mode::Peek {
                    out.push(Disarm(Wake::PeekEnd));
                }
                if self.mode != Mode::Open && !self.open_on_click {
                    out.push(Arm(Wake::Open, OPEN_AFTER));
                }
            }
            Event::Leave => {
                self.hovered = false;
                out.push(Disarm(Wake::Open));
                match self.mode {
                    Mode::Open if self.may_close() => out.push(Arm(Wake::Close, CLOSE_AFTER)),
                    Mode::Peek => out.push(Arm(Wake::PeekEnd, 900)),
                    _ => {}
                }
            }
            Event::Click => {
                if self.mode != Mode::Open {
                    out.push(Disarm(Wake::Open));
                    out.push(Disarm(Wake::PeekEnd));
                    self.go(Mode::Open, &mut out);
                }
            }
            Event::DragIn => {
                self.hovered = true;
                out.extend([Disarm(Wake::Open), Disarm(Wake::Close), Disarm(Wake::PeekEnd)]);
                self.go(Mode::Open, &mut out);
            }
            Event::DragOut => {
                self.hovered = false;
                if self.mode == Mode::Open && self.may_close() {
                    out.push(Arm(Wake::Close, CLOSE_AFTER * 2));
                }
            }
            Event::Peek(ms) => {
                if self.mode != Mode::Open {
                    self.go(Mode::Peek, &mut out);
                    if !self.hovered {
                        out.push(Arm(Wake::PeekEnd, ms));
                    }
                }
            }
            Event::Toggle => {
                out.extend([Disarm(Wake::Open), Disarm(Wake::Close), Disarm(Wake::PeekEnd)]);
                if self.mode == Mode::Open {
                    self.pinned = false;
                    self.go(Mode::Closed, &mut out);
                } else {
                    self.called = true;
                    self.go(Mode::Open, &mut out);
                }
            }
            Event::Pin(yes) => {
                self.pinned = yes;
                if yes {
                    out.push(Disarm(Wake::Close));
                } else if self.mode == Mode::Open && self.may_close() {
                    out.push(Arm(Wake::Close, CLOSE_AFTER));
                }
            }
            Event::Hold(yes) => {
                self.held = yes;
                if !yes && self.mode == Mode::Open && self.may_close() {
                    out.push(Arm(Wake::Close, CLOSE_AFTER));
                }
            }
            Event::Woke(Wake::Open) => {
                if self.hovered {
                    out.push(Disarm(Wake::PeekEnd));
                    self.go(Mode::Open, &mut out);
                }
            }
            Event::Woke(Wake::Close) => {
                if self.mode == Mode::Open && self.may_close() {
                    self.go(Mode::Closed, &mut out);
                }
            }
            Event::Woke(Wake::PeekEnd) => {
                if self.mode == Mode::Peek && !self.hovered {
                    self.go(Mode::Closed, &mut out);
                }
            }
            Event::Dismiss => {
                if self.mode == Mode::Open && !self.pinned && !self.hovered {
                    self.go(Mode::Closed, &mut out);
                }
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::{Effect::*, Event::*, *};

    #[test]
    fn a_passing_pointer_does_not_open_it() {
        let mut i = Island::default();
        assert_eq!(i.on(Enter), [Disarm(Wake::Close), Arm(Wake::Open, OPEN_AFTER)]);
        assert_eq!(i.on(Leave), [Disarm(Wake::Open)]);
        assert!(i.on(Woke(Wake::Open)).is_empty(), "a late timer must do nothing");
        assert_eq!(i.mode, Mode::Closed);
    }

    #[test]
    fn rests_opens_and_closes() {
        let mut i = Island::default();
        i.on(Enter);
        assert!(i.on(Woke(Wake::Open)).contains(&Changed));
        assert_eq!(i.mode, Mode::Open);
        assert_eq!(i.on(Leave), [Disarm(Wake::Open), Arm(Wake::Close, CLOSE_AFTER)]);
        i.on(Enter);
        i.on(Woke(Wake::Close));
        assert_eq!(i.mode, Mode::Open, "came back in time");
        i.on(Leave);
        i.on(Woke(Wake::Close));
        assert_eq!(i.mode, Mode::Closed);
    }

    #[test]
    fn peeks_end_by_themselves_and_never_shrink_an_open_island() {
        let mut i = Island::default();
        assert_eq!(i.on(Peek(1500)), [Changed, Arm(Wake::PeekEnd, 1500)]);
        assert_eq!(i.on(Peek(1500)), [Arm(Wake::PeekEnd, 1500)], "turning the volume more keeps it there");
        i.on(Woke(Wake::PeekEnd));
        assert_eq!(i.mode, Mode::Closed);
        i.on(Toggle);
        assert!(i.on(Peek(1500)).is_empty());
        assert_eq!(i.mode, Mode::Open);
    }

    #[test]
    fn pinned_held_and_called_stay_open() {
        let mut i = Island::default();
        i.on(Toggle);
        i.on(Woke(Wake::Close));
        assert_eq!(i.mode, Mode::Open);
        i.on(Enter);
        i.on(Pin(true));
        i.on(Leave);
        i.on(Woke(Wake::Close));
        assert_eq!(i.mode, Mode::Open);
        assert_eq!(i.on(Pin(false)), [Arm(Wake::Close, CLOSE_AFTER)]);
        i.on(Hold(true));
        i.on(Woke(Wake::Close));
        assert_eq!(i.mode, Mode::Open);
        i.on(Hold(false));
        i.on(Woke(Wake::Close));
        assert_eq!(i.mode, Mode::Closed);
    }

    #[test]
    fn click_to_open_ignores_hover() {
        let mut i = Island { open_on_click: true, ..Default::default() };
        assert_eq!(i.on(Enter), [Disarm(Wake::Close)]);
        assert!(i.on(Click).contains(&Changed));
        assert_eq!(i.mode, Mode::Open);
    }
}
