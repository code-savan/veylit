//! Springs, and the three motion levels.
//!
//! The screen's compositor runs the springs. The same maths lives here so that an animation
//! caught halfway can be carried on from exactly where it is, at the speed it was moving.

use serde::{Deserialize, Serialize};

/// A damped spring. `response` is the undamped period in seconds; `damping` of 1 never overshoots.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spring {
    pub response: f32,
    pub damping: f32,
}

impl Spring {
    pub const fn new(response: f32, damping: f32) -> Self {
        Self { response, damping }
    }

    /// Position and speed after `t` seconds, starting at `from` with speed `v0`, heading for `to`.
    pub fn at(self, t: f32, from: f32, to: f32, v0: f32) -> (f32, f32) {
        let t = t.max(0.0);
        let w = std::f32::consts::TAU / self.response.max(0.001);
        let z = self.damping.clamp(0.05, 1.0);
        let y0 = from - to;
        let decay = (-z * w * t).exp();
        if z >= 0.9999 {
            let c = v0 + w * y0;
            return (to + decay * (y0 + c * t), decay * (c - w * (y0 + c * t)));
        }
        let wd = w * (1.0 - z * z).sqrt();
        let c = (v0 + z * w * y0) / wd;
        let (sin, cos) = (wd * t).sin_cos();
        let y = decay * (y0 * cos + c * sin);
        (to + y, decay * (c * wd * cos - y0 * wd * sin) - z * w * y)
    }

    /// Seconds until the spring stays within `within` of its target.
    pub fn settles_after(self, distance: f32, within: f32) -> f32 {
        let ratio = (distance.abs() / within.max(1e-4)).max(1.0);
        let w = std::f32::consts::TAU / self.response.max(0.001);
        // The extra term covers the slower tail of a spring that doesn't overshoot.
        (ratio.ln() + 1.6) / (w * self.damping.clamp(0.05, 1.0))
    }
}

/// A value on its way somewhere. Retargeting it mid-flight keeps its speed.
#[derive(Clone, Copy, Debug)]
pub struct Moving {
    from: f32,
    to: f32,
    v0: f32,
    started: f64,
    spring: Spring,
}

impl Moving {
    pub fn at_rest(value: f32) -> Self {
        Self { from: value, to: value, v0: 0.0, started: 0.0, spring: Spring::new(0.3, 1.0) }
    }

    pub fn target(&self) -> f32 {
        self.to
    }

    pub fn now(&self, clock: f64) -> (f32, f32) {
        self.spring.at((clock - self.started) as f32, self.from, self.to, self.v0)
    }

    /// Points it somewhere new. Returns the speed it is carrying, for the compositor.
    pub fn retarget(&mut self, to: f32, spring: Spring, clock: f64) -> f32 {
        let (x, v) = self.now(clock);
        *self = Self { from: x, to, v0: v, started: clock, spring };
        v
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Level {
    /// Nearly still: things fade and slide a short way.
    Calm,
    /// A soft spring that never overshoots.
    #[default]
    Standard,
    /// Stretches as it opens and settles with a small bounce.
    Lively,
}

/// Every animation in the app picks its numbers from here.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Tokens {
    pub grow_w: Spring,
    pub grow_h: Spring,
    pub shrink: Spring,
    /// Size changes while closed, when something new turns up.
    pub morph: Spring,
    /// Hover and press.
    pub snappy: Spring,
    /// How far new content slides in, in points.
    pub slide: f32,
    /// New content starts this small.
    pub scale_from: f32,
    pub fade_in: f32,
    pub fade_out: f32,
    /// Content waits this long for the island to open up around it.
    pub content_delay: f32,
    /// How much the closed island swells under the pointer.
    pub hover_scale: f32,
    /// The bump when something lands in the island.
    pub bump: f32,
}

impl Level {
    pub fn tokens(self) -> Tokens {
        match self {
            Level::Calm => Tokens {
                grow_w: Spring::new(0.24, 1.0),
                grow_h: Spring::new(0.24, 1.0),
                shrink: Spring::new(0.22, 1.0),
                morph: Spring::new(0.22, 1.0),
                snappy: Spring::new(0.18, 1.0),
                slide: 2.0,
                scale_from: 1.0,
                fade_in: 0.16,
                fade_out: 0.08,
                content_delay: 0.03,
                hover_scale: 1.0,
                bump: 0.0,
            },
            Level::Standard => Tokens {
                grow_w: Spring::new(0.34, 1.0),
                grow_h: Spring::new(0.36, 1.0),
                shrink: Spring::new(0.30, 1.0),
                morph: Spring::new(0.30, 1.0),
                snappy: Spring::new(0.20, 1.0),
                slide: 6.0,
                scale_from: 0.97,
                fade_in: 0.20,
                fade_out: 0.09,
                content_delay: 0.05,
                hover_scale: 1.04,
                bump: 0.05,
            },
            // Width and height run on different springs: that is what reads as a drop of liquid.
            Level::Lively => Tokens {
                grow_w: Spring::new(0.40, 0.66),
                grow_h: Spring::new(0.46, 0.74),
                shrink: Spring::new(0.36, 0.80),
                morph: Spring::new(0.38, 0.70),
                snappy: Spring::new(0.26, 0.68),
                slide: 12.0,
                scale_from: 0.92,
                fade_in: 0.22,
                fade_out: 0.10,
                content_delay: 0.07,
                hover_scale: 1.07,
                bump: 0.09,
            },
        }
    }

    /// The computer's own "no animations" setting always wins.
    pub fn respecting(self, system_allows_motion: bool) -> Self {
        if system_allows_motion { self } else { Level::Calm }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn starts_where_it_is_and_arrives() {
        for z in [0.6, 0.8, 1.0] {
            let s = Spring::new(0.36, z);
            let (x, v) = s.at(0.0, 10.0, 200.0, 35.0);
            assert!((x - 10.0).abs() < 1e-3 && (v - 35.0).abs() < 1e-2, "z={z} x={x} v={v}");
            let (x, v) = s.at(3.0, 10.0, 200.0, 35.0);
            assert!((x - 200.0).abs() < 1e-2 && v.abs() < 0.1);
        }
    }

    #[test]
    fn speed_is_the_slope_of_position() {
        for z in [0.66, 1.0] {
            let s = Spring::new(0.4, z);
            for i in 1..20 {
                let t = i as f32 * 0.03;
                let h = 1e-3;
                let slope = (s.at(t + h, 0.0, 300.0, 0.0).0 - s.at(t - h, 0.0, 300.0, 0.0).0) / (2.0 * h);
                let v = s.at(t, 0.0, 300.0, 0.0).1;
                assert!((slope - v).abs() < 12.0, "z={z} t={t}: {slope} vs {v}");
            }
        }
    }

    #[test]
    fn only_lively_overshoots() {
        let peak = |s: Spring| (0..400).map(|i| s.at(i as f32 * 0.005, 0.0, 100.0, 0.0).0).fold(0.0, f32::max);
        for level in [Level::Calm, Level::Standard] {
            let t = level.tokens();
            for s in [t.grow_w, t.grow_h, t.shrink, t.morph] {
                assert!(peak(s) <= 100.01, "{level:?} overshot to {}", peak(s));
            }
        }
        let p = peak(Level::Lively.tokens().grow_w);
        assert!(p > 102.0 && p < 112.0, "a small bounce, not a wobble: {p}");
    }

    #[test]
    fn interrupting_keeps_place_and_speed() {
        let mut m = Moving::at_rest(100.0);
        m.retarget(480.0, Spring::new(0.36, 1.0), 10.0);
        let (x, v) = m.now(10.1);
        assert!(x > 100.0 && x < 480.0 && v > 0.0);
        let carried = m.retarget(100.0, Spring::new(0.3, 1.0), 10.1);
        assert!((carried - v).abs() < 1e-3);
        let (x2, v2) = m.now(10.1);
        assert!((x2 - x).abs() < 1e-2 && (v2 - v).abs() < 0.5);
        // It was moving outwards, so it drifts on a little before it turns back.
        assert!(m.now(10.11).0 > x);
        assert!((m.now(13.0).0 - 100.0).abs() < 0.01);
    }

    #[test]
    fn settle_time_is_long_enough_and_not_silly() {
        for level in [Level::Calm, Level::Standard, Level::Lively] {
            let t = level.tokens();
            for s in [t.grow_w, t.grow_h, t.shrink] {
                let end = s.settles_after(400.0, 0.5);
                assert!(end < 1.5, "{end}");
                for i in 0..50 {
                    let x = s.at(end + i as f32 * 0.01, 0.0, 400.0, 0.0).0;
                    assert!((x - 400.0).abs() < 1.5, "{level:?} {s:?} still at {x}");
                }
            }
        }
    }

    #[test]
    fn system_setting_wins() {
        assert_eq!(Level::Lively.respecting(false), Level::Calm);
        assert_eq!(Level::Lively.respecting(true), Level::Lively);
    }
}
