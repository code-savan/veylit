//! A drawing list. Screens are laid out here as plain data, then painted by whoever can paint.
//!
//! Nothing in a scene ticks. Things that move by themselves (the sound wave, a progress line)
//! are listed as `live` and handed to the compositor, so a playing song costs no processor time.

use crate::color::{Color, ink};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

pub const fn rect(x: f32, y: f32, w: f32, h: f32) -> Rect {
    Rect { x, y, w, h }
}

impl Rect {
    pub fn right(self) -> f32 {
        self.x + self.w
    }
    pub fn bottom(self) -> f32 {
        self.y + self.h
    }
    pub fn contains(self, x: f32, y: f32) -> bool {
        x >= self.x && x < self.right() && y >= self.y && y < self.bottom()
    }
    pub fn inset(self, by: f32) -> Self {
        rect(self.x + by, self.y + by, (self.w - by * 2.0).max(0.0), (self.h - by * 2.0).max(0.0))
    }
    pub fn moved(self, dx: f32, dy: f32) -> Self {
        rect(self.x + dx, self.y + dy, self.w, self.h)
    }
    /// A box of this size in the middle.
    pub fn center(self, w: f32, h: f32) -> Self {
        rect(self.x + (self.w - w) / 2.0, self.y + (self.h - h) / 2.0, w, h)
    }
    pub fn inside(self, outer: Rect) -> bool {
        self.x >= outer.x - 0.5 && self.y >= outer.y - 0.5 && self.right() <= outer.right() + 0.5 && self.bottom() <= outer.bottom() + 0.5
    }
}

/// The type scale. Four sizes for words and one for a big number, used everywhere.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Type {
    /// 11: labels, times
    Caption,
    /// 12: supporting text
    Small,
    /// 13: most text
    Body,
    /// 16: the one title on a card
    Title,
    /// 34: a timer's digits
    Display,
}

impl Type {
    pub const ALL: [Type; 5] = [Type::Caption, Type::Small, Type::Body, Type::Title, Type::Display];
    pub const fn size(self) -> f32 {
        match self {
            Type::Caption => 11.0,
            Type::Small => 12.0,
            Type::Body => 13.0,
            Type::Title => 16.0,
            Type::Display => 34.0,
        }
    }
    pub const fn line(self) -> f32 {
        match self {
            Type::Caption => 15.0,
            Type::Small => 16.0,
            Type::Body => 18.0,
            Type::Title => 22.0,
            Type::Display => 44.0,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Align {
    Start,
    Center,
    End,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Item {
    Fill { rect: Rect, radius: f32, color: Color },
    /// Top to bottom.
    Gradient { rect: Rect, radius: f32, from: Color, to: Color },
    Stroke { rect: Rect, radius: f32, width: f32, color: Color },
    Text { rect: Rect, text: String, style: Type, bold: bool, align: Align, lines: u32, color: Color },
    /// A glyph from Windows' own icon font.
    Icon { rect: Rect, glyph: char, size: f32, color: Color },
    Image { rect: Rect, radius: f32, image: ImageKey, fade: f32 },
    /// A ring filled clockwise from the top.
    Ring { rect: Rect, width: f32, progress: f32, color: Color, track: Color },
    /// A soft cloud of colour.
    Glow { rect: Rect, color: Color },
    PushClip { rect: Rect, radius: f32 },
    PopClip,
}

/// Which picture to paint. The app looks these up; the scene never holds pixels.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum ImageKey {
    Cover(u64),
    /// An app's icon, by its path or id.
    App(String),
    /// A file's thumbnail or icon.
    File(String),
    /// A copied picture, by its row in the clipboard store.
    Clip(i64),
}

/// Something the compositor keeps moving without us.
#[derive(Clone, Debug, PartialEq)]
pub enum Live {
    /// Little bars that dance while music plays.
    Wave { rect: Rect, color: Color, playing: bool },
    /// A line that fills from `from` to 1 over `seconds`, or stands still when that is 0.
    Progress { rect: Rect, color: Color, track: Color, from: f32, seconds: f32 },
    /// A dot that breathes.
    Pulse { rect: Rect, color: Color },
}

/// What a click means. `A` is the screen's own list of actions.
#[derive(Clone, Debug, PartialEq)]
pub struct Hit<A> {
    pub rect: Rect,
    pub action: A,
    /// Read out by a screen reader and shown as the button's name.
    pub label: String,
    /// The click also reports how far along the area it landed, 0 to 1.
    pub slider: bool,
}

#[derive(Clone, Debug)]
pub struct Scene<A> {
    pub w: f32,
    pub h: f32,
    pub items: Vec<Item>,
    pub live: Vec<Live>,
    pub hits: Vec<Hit<A>>,
}

/// Where the pointer is, so the thing under it can light up.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Pointer {
    pub at: Option<(f32, f32)>,
    pub down: bool,
}

impl Pointer {
    pub fn over(&self, r: Rect) -> bool {
        self.at.is_some_and(|(x, y)| r.contains(x, y))
    }
    /// Button background: quiet, hovered or pressed.
    pub fn fill(&self, r: Rect, quiet: Color) -> Color {
        match (self.over(r), self.down) {
            (true, true) => ink::FILL_PRESSED,
            (true, false) => ink::FILL_HOVER,
            _ => quiet,
        }
    }
}

const CLEAR: Color = Color::white(0.0);

impl<A: Clone> Scene<A> {
    pub fn new(w: f32, h: f32) -> Self {
        Self { w, h, items: vec![], live: vec![], hits: vec![] }
    }
    pub fn fill(&mut self, rect: Rect, radius: f32, color: Color) {
        if color.a > 0.0 && rect.w > 0.0 && rect.h > 0.0 {
            self.items.push(Item::Fill { rect, radius, color });
        }
    }
    pub fn stroke(&mut self, rect: Rect, radius: f32, width: f32, color: Color) {
        self.items.push(Item::Stroke { rect, radius, width, color });
    }
    pub fn text(&mut self, rect: Rect, text: impl Into<String>, style: Type, color: Color) {
        self.put(rect, text, style, false, Align::Start, 1, color);
    }
    pub fn bold(&mut self, rect: Rect, text: impl Into<String>, style: Type, color: Color) {
        self.put(rect, text, style, true, Align::Start, 1, color);
    }
    #[allow(clippy::too_many_arguments)]
    pub fn put(&mut self, rect: Rect, text: impl Into<String>, style: Type, bold: bool, align: Align, lines: u32, color: Color) {
        let text = text.into();
        if !text.is_empty() && rect.w > 0.0 {
            self.items.push(Item::Text { rect, text, style, bold, align, lines, color });
        }
    }
    pub fn icon(&mut self, rect: Rect, glyph: char, size: f32, color: Color) {
        self.items.push(Item::Icon { rect, glyph, size, color });
    }
    pub fn image(&mut self, rect: Rect, radius: f32, image: ImageKey) {
        self.items.push(Item::Image { rect, radius, image, fade: 1.0 });
    }
    pub fn hit(&mut self, rect: Rect, action: A, label: impl Into<String>) {
        self.hits.push(Hit { rect, action, label: label.into(), slider: false });
    }
    pub fn slider(&mut self, rect: Rect, action: A, label: impl Into<String>) {
        self.hits.push(Hit { rect, action, label: label.into(), slider: true });
    }

    /// A round icon button.
    #[allow(clippy::too_many_arguments)]
    pub fn icon_button(&mut self, r: Rect, glyph: char, size: f32, color: Color, p: &Pointer, action: A, label: &str) {
        self.fill(r, r.h / 2.0, p.fill(r, CLEAR));
        self.icon(r, glyph, size, color);
        self.hit(r, action, label);
    }

    /// A small labelled button. Returns its box, so the next one can sit beside it.
    #[allow(clippy::too_many_arguments)]
    pub fn chip(&mut self, x: f32, y: f32, text: &str, strong: bool, p: &Pointer, action: A) -> Rect {
        let r = rect(x, y, chip_width(text), 26.0);
        if strong {
            self.fill(r, 13.0, if p.over(r) { Color::white(1.0) } else { Color::white(0.92) });
            self.put(r, text, Type::Small, true, Align::Center, 1, Color::black(0.9));
        } else {
            self.fill(r, 13.0, p.fill(r, ink::FILL));
            self.put(r, text, Type::Small, true, Align::Center, 1, ink::PRIMARY);
        }
        self.hit(r, action, text);
        r
    }

    /// A slider track with its filled part.
    pub fn bar(&mut self, r: Rect, value: f32, color: Color) {
        self.fill(r, r.h / 2.0, Color::white(0.16));
        let w = (r.w * value.clamp(0.0, 1.0)).max(if value > 0.001 { r.h } else { 0.0 });
        self.fill(rect(r.x, r.y, w, r.h), r.h / 2.0, color);
    }

    /// The topmost thing under the pointer, and how far along it the pointer is.
    pub fn hit_at(&self, x: f32, y: f32) -> Option<(&Hit<A>, f32)> {
        let hit = self.hits.iter().rev().find(|h| h.rect.contains(x, y))?;
        Some((hit, ((x - hit.rect.x) / hit.rect.w.max(1.0)).clamp(0.0, 1.0)))
    }

    /// Lays another scene into this one.
    pub fn add<B: Clone>(&mut self, other: Scene<B>, dx: f32, dy: f32, map: impl Fn(B) -> A) {
        for mut item in other.items {
            match &mut item {
                Item::Fill { rect, .. }
                | Item::Gradient { rect, .. }
                | Item::Stroke { rect, .. }
                | Item::Text { rect, .. }
                | Item::Icon { rect, .. }
                | Item::Image { rect, .. }
                | Item::Ring { rect, .. }
                | Item::Glow { rect, .. }
                | Item::PushClip { rect, .. } => *rect = rect.moved(dx, dy),
                Item::PopClip => {}
            }
            self.items.push(item);
        }
        for mut live in other.live {
            match &mut live {
                Live::Wave { rect, .. } | Live::Progress { rect, .. } | Live::Pulse { rect, .. } => *rect = rect.moved(dx, dy),
            }
            self.live.push(live);
        }
        for h in other.hits {
            self.hits.push(Hit { rect: h.rect.moved(dx, dy), action: map(h.action), label: h.label, slider: h.slider });
        }
    }
}

pub fn chip_width(text: &str) -> f32 {
    (width(text, Type::Small, true) + 24.0).ceil()
}

/// Roughly how wide a line of text is. Only used to size pills and chips around a word;
/// real text is measured and cut by the painter.
pub fn width(text: &str, style: Type, bold: bool) -> f32 {
    let em: f32 = text
        .chars()
        .map(|c| match c {
            'i' | 'j' | 'l' | 'I' | '.' | ',' | ':' | ';' | '\'' | '|' | '!' => 0.26,
            ' ' | 'f' | 't' | 'r' | '(' | ')' | '-' | '/' => 0.35,
            'm' | 'w' | 'M' | 'W' | '%' | '@' => 0.87,
            '0'..='9' => 0.54,
            'A'..='Z' => 0.64,
            c if (c as u32) > 0x2E80 => 1.0,
            _ => 0.54,
        })
        .sum();
    em * style.size() * if bold { 1.05 } else { 1.0 }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_last_thing_drawn_gets_the_click() {
        let mut s: Scene<u8> = Scene::new(100.0, 100.0);
        s.hit(rect(0.0, 0.0, 100.0, 100.0), 1, "card");
        s.slider(rect(10.0, 10.0, 50.0, 10.0), 2, "volume");
        let (h, along) = s.hit_at(35.0, 15.0).unwrap();
        assert_eq!((h.action, h.slider), (2, true));
        assert!((along - 0.5).abs() < 0.01);
        assert_eq!(s.hit_at(90.0, 90.0).unwrap().0.action, 1);
        assert!(s.hit_at(100.0, 50.0).is_none());
    }

    #[test]
    fn nested_scenes_move_their_hits_too() {
        let mut inner: Scene<u8> = Scene::new(20.0, 20.0);
        inner.hit(rect(0.0, 0.0, 20.0, 20.0), 7, "x");
        inner.live.push(Live::Pulse { rect: rect(1.0, 1.0, 2.0, 2.0), color: Color::white(1.0) });
        let mut outer: Scene<u16> = Scene::new(100.0, 100.0);
        outer.add(inner, 40.0, 30.0, |a| a as u16 * 10);
        assert_eq!(outer.hit_at(45.0, 35.0).unwrap().0.action, 70);
        assert!(outer.hit_at(5.0, 5.0).is_none());
        assert!(matches!(outer.live[0], Live::Pulse { rect, .. } if rect.x == 41.0 && rect.y == 31.0));
    }
}
