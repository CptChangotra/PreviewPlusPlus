//! How large a page appears at first: upright pages as a whole, wide ones as wide as the note.

use model::pdf::PageSize;

const SCALES: std::ops::RangeInclusive<f64> = 0.1..=5.0;
const BESIDE_PAGES: f64 = 18.0;
const ABOVE_AND_BELOW: f64 = 12.0;

pub fn allowed(scale: f64) -> f64 {
    if scale.is_finite() { scale.clamp(*SCALES.start(), *SCALES.end()) } else { 1.0 }
}

pub const fn is_upright(page: PageSize) -> bool {
    page.height > page.width
}

pub fn fitting(page: PageSize, (width, height): (f64, f64)) -> f64 {
    if page.width <= 0.0 || page.height <= 0.0 || width <= 0.0 || height <= 0.0 {
        return 1.0;
    }
    allowed(if is_upright(page) {
        (height - ABOVE_AND_BELOW).max(1.0) / page.height
    } else {
        (width - BESIDE_PAGES).max(1.0) / page.width
    })
}

/// Trackpads report many small steps, mouse wheels a few large ones.
pub fn turned(delta: f64) -> f64 {
    (-delta.clamp(-40.0, 40.0) * 0.025).exp()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn upright_pages_fit_as_a_whole_and_wide_ones_in_width() {
        let upright = PageSize { width: 300.0, height: 400.0 };
        assert_eq!(fitting(upright, (900.0, 212.0)), 0.5);
        let wide = PageSize { width: 800.0, height: 450.0 };
        assert_eq!(fitting(wide, (418.0, 100.0)), 0.5);
        assert_eq!(fitting(wide, (90_000.0, 100.0)), 5.0);
        assert_eq!(fitting(PageSize { width: 0.0, height: 0.0 }, (418.0, 100.0)), 1.0);
    }

    #[test]
    fn turning_the_wheel_up_enlarges() {
        assert!(turned(-10.0) > 1.0 && turned(10.0) < 1.0);
        assert_eq!(turned(-400.0), turned(-40.0));
        assert_eq!(allowed(f64::NAN), 1.0);
    }
}
