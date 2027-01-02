//! Colours, the ink they come in, and the two colours an album cover lends the island.

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Color {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

impl Color {
    pub const fn rgb(r: f32, g: f32, b: f32) -> Self {
        Self { r, g, b, a: 1.0 }
    }
    pub const fn white(a: f32) -> Self {
        Self { r: 1.0, g: 1.0, b: 1.0, a }
    }
    pub const fn black(a: f32) -> Self {
        Self { r: 0.0, g: 0.0, b: 0.0, a }
    }
    pub const fn hex(v: u32) -> Self {
        Self::rgb(((v >> 16) & 255) as f32 / 255.0, ((v >> 8) & 255) as f32 / 255.0, (v & 255) as f32 / 255.0)
    }
    pub const fn alpha(self, a: f32) -> Self {
        Self { a, ..self }
    }
    pub fn bytes(self) -> [u8; 4] {
        let q = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
        [q(self.r), q(self.g), q(self.b), q(self.a)]
    }
    pub fn mix(self, other: Self, t: f32) -> Self {
        let m = |a: f32, b: f32| a + (b - a) * t;
        Self { r: m(self.r, other.r), g: m(self.g, other.g), b: m(self.b, other.b), a: m(self.a, other.a) }
    }
    fn hsv(self) -> (f32, f32, f32) {
        let max = self.r.max(self.g).max(self.b);
        let min = self.r.min(self.g).min(self.b);
        let d = max - min;
        let h = if d < 1e-5 {
            0.0
        } else if max == self.r {
            ((self.g - self.b) / d).rem_euclid(6.0)
        } else if max == self.g {
            (self.b - self.r) / d + 2.0
        } else {
            (self.r - self.g) / d + 4.0
        };
        (h / 6.0, if max > 0.0 { d / max } else { 0.0 }, max)
    }
    fn from_hsv(h: f32, s: f32, v: f32) -> Self {
        let h = h.rem_euclid(1.0) * 6.0;
        let c = v * s;
        let x = c * (1.0 - (h % 2.0 - 1.0).abs());
        let (r, g, b) = match h as u32 {
            0 => (c, x, 0.0),
            1 => (x, c, 0.0),
            2 => (0.0, c, x),
            3 => (0.0, x, c),
            4 => (x, 0.0, c),
            _ => (c, 0.0, x),
        };
        let m = v - c;
        Self::rgb(r + m, g + m, b + m)
    }
    /// A colour for a name, always the same one. Used for app colours.
    pub fn for_name(name: &str) -> Self {
        let h = name.bytes().fold(2166136261u32, |h, b| (h ^ b as u32).wrapping_mul(16777619));
        Self::from_hsv((h % 360) as f32 / 360.0, 0.55, 0.95)
    }
}

/// The ink everything is drawn in. Same values as the Mac app.
pub mod ink {
    use super::Color;
    pub const PRIMARY: Color = Color::white(1.0);
    pub const SECONDARY: Color = Color::white(0.68);
    pub const TERTIARY: Color = Color::white(0.5);
    pub const QUATERNARY: Color = Color::white(0.3);
    pub const FILL: Color = Color::white(0.08);
    pub const FILL_HOVER: Color = Color::white(0.13);
    pub const FILL_PRESSED: Color = Color::white(0.2);
    pub const WELL: Color = Color::white(0.07);
    pub const SELECTED: Color = Color::white(0.17);
    pub const HAIRLINE: Color = Color::white(0.08);
    pub const FOCUS: Color = Color::rgb(0.36, 0.86, 0.62);
    pub const ALARM: Color = Color::rgb(1.0, 0.62, 0.24);
    pub const DANGER: Color = Color::rgb(1.0, 0.36, 0.34);
    pub const PRO: Color = Color::rgb(0.62, 0.66, 1.0);
}

/// Two colours from a cover: the strongest, and the strongest that looks different from it.
/// `pixels` is BGRA. Grey covers give soft greys, so the glow never invents a colour.
pub fn cover_colors(pixels: &[u8]) -> [Color; 2] {
    const BINS: usize = 24;
    let mut weight = [0f32; BINS];
    let mut sum = [(0f32, 0f32, 0f32); BINS];
    let (mut grey, mut n) = (0f32, 0f32);
    let step = (pixels.len() / 4 / 4096).max(1);
    for p in pixels.as_chunks::<4>().0.iter().step_by(step) {
        let c = Color::rgb(p[2] as f32 / 255.0, p[1] as f32 / 255.0, p[0] as f32 / 255.0);
        let (h, s, v) = c.hsv();
        grey += v;
        n += 1.0;
        if s < 0.18 || v < 0.16 {
            continue;
        }
        let bin = ((h * BINS as f32) as usize).min(BINS - 1);
        let w = s * s * v;
        weight[bin] += w;
        sum[bin].0 += c.r * w;
        sum[bin].1 += c.g * w;
        sum[bin].2 += c.b * w;
    }
    let strongest = |away_from: Option<usize>| {
        (0..BINS)
            .filter(|&i| away_from.is_none_or(|a| (i as i32 - a as i32).rem_euclid(BINS as i32).min((a as i32 - i as i32).rem_euclid(BINS as i32)) >= 3))
            .max_by(|&a, &b| weight[a].total_cmp(&weight[b]))
            .filter(|&i| weight[i] > n * 0.004)
    };
    let lift = |i: usize| {
        let (r, g, b) = sum[i];
        let (h, s, _) = Color::rgb(r / weight[i], g / weight[i], b / weight[i]).hsv();
        // Bright enough to read as light on black, whatever the cover's own brightness.
        Color::from_hsv(h, s.clamp(0.45, 0.8), 0.95)
    };
    match strongest(None) {
        None => {
            let v = if n > 0.0 { (grey / n).clamp(0.45, 0.85) } else { 0.6 };
            [Color::rgb(v, v, v), Color::rgb(v * 0.7, v * 0.7, v * 0.7)]
        }
        Some(a) => {
            let first = lift(a);
            [first, strongest(Some(a)).map(lift).unwrap_or(first.mix(Color::white(1.0), 0.25))]
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn flat(bgr: [u8; 3], n: usize) -> Vec<u8> {
        [bgr[0], bgr[1], bgr[2], 255].repeat(n)
    }

    #[test]
    fn finds_both_colours() {
        let mut p = flat([20, 30, 220], 3000); // red
        p.extend(flat([210, 90, 20], 1500)); // blue
        p.extend(flat([10, 10, 10], 4000)); // black background
        let [a, b] = cover_colors(&p);
        assert!(a.r > 0.8 && a.g < 0.6 && a.b < 0.6, "{a:?}");
        assert!(b.b > 0.8 && b.r < 0.6, "{b:?}");
    }

    #[test]
    fn grey_stays_grey() {
        let [a, _] = cover_colors(&flat([128, 128, 128], 1000));
        assert!((a.r - a.g).abs() < 0.01 && (a.g - a.b).abs() < 0.01);
        let [a, _] = cover_colors(&[]);
        assert!(a.r > 0.3);
    }

    #[test]
    fn hsv_round_trip() {
        for c in [Color::hex(0x3A7BD5), Color::hex(0xFF8800), Color::hex(0x22CC88), Color::hex(0xAA33EE)] {
            let (h, s, v) = c.hsv();
            let d = Color::from_hsv(h, s, v);
            assert!((c.r - d.r).abs() < 0.01 && (c.g - d.g).abs() < 0.01 && (c.b - d.b).abs() < 0.01, "{c:?} {d:?}");
        }
    }
}
