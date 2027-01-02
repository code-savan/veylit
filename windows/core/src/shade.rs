//! Soft edges, worked out once: the shadow under the island and the glow around it.

/// A blurred rounded square as 8-bit alpha. `margin` is how far the softness reaches.
/// The compositor stretches the middle, so one small picture fits every size of island.
pub struct Soft {
    pub size: usize,
    /// Pixels from each side that must not be stretched.
    pub inset: usize,
    pub alpha: Vec<u8>,
}

pub fn soft_square(radius: f32, margin: f32) -> Soft {
    let (radius, margin) = (radius.max(1.0), margin.max(1.0));
    let inset = (radius + margin).ceil() as usize;
    let size = inset * 2 + 2;
    let mut alpha = Vec::with_capacity(size * size);
    let half = size as f32 / 2.0;
    let edge = half - margin;
    for y in 0..size {
        for x in 0..size {
            let (px, py) = ((x as f32 + 0.5 - half).abs() - (edge - radius), (y as f32 + 0.5 - half).abs() - (edge - radius));
            // Distance from the rounded edge: below zero is inside.
            let d = px.max(0.0).hypot(py.max(0.0)) + px.max(py).min(0.0) - radius;
            let t = (0.5 - d / (margin * 2.0)).clamp(0.0, 1.0);
            // A smooth fall that is exactly nothing at the picture's own edge.
            let s = ((t * 2.0).min(1.0)).powf(2.4) * 0.5 + if t > 0.5 { (t - 0.5) * (2.0 - t * 2.0 + 1.0) } else { 0.0 };
            alpha.push((s.clamp(0.0, 1.0) * 255.0).round() as u8);
        }
    }
    Soft { size, inset, alpha }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn soft_from_the_middle_to_nothing_at_the_edge() {
        let s = soft_square(16.0, 30.0);
        let mid = s.size / 2;
        let row: Vec<u8> = (0..=mid).map(|x| s.alpha[mid * s.size + x]).collect();
        assert!(row[0] <= 1, "hard edge: {}", row[0]);
        assert!(row[mid] > 180, "weak middle: {}", row[mid]);
        assert!(row.windows(2).all(|w| w[1] >= w[0]), "not smooth");
        assert!(row.windows(2).all(|w| w[1] - w[0] < 16), "a visible step");
        assert_eq!(s.inset * 2 + 2, s.size);
    }
}
