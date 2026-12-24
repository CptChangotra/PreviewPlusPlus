//! Documents with more links are larger.

pub fn radius(links: usize) -> f64 {
    (3.5 + (links as f64).sqrt() * 2.2).clamp(3.0, 16.0)
}

/// Other dots stay this far away.
pub fn elbow_room(links: usize) -> f64 {
    radius(links) + 4.0
}

/// How strongly a dot pushes the others away.
pub fn weight(links: usize) -> f64 {
    1.0 + 0.16 * (links as f64).sqrt()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dots_grow_with_their_links_up_to_a_limit() {
        assert!(radius(0) >= 3.0);
        assert!(radius(0) < radius(1) && radius(1) < radius(9));
        assert!((radius(100) - 16.0).abs() < 1e-9);
    }
}
