//! How large a document is shown (Swift: AutoFitCalculator, PDFZoomSnapCalculator).

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Zoom {
    FitWidth,
    /// Fits the height, unless the page would then be too wide.
    #[default]
    FitPage,
    Scale(f64),
}

impl Zoom {
    /// One press of "Zoom In".
    pub const STEP: f64 = 0.25;
    pub const MIN: f64 = 0.1;
    pub const MAX: f64 = 8.0;

    /// The zoom after a step. It stops at each of the `fits` on the way, so that fitting the
    /// window exactly is never skipped.
    pub fn step(current: f64, by: f64, fits: &[(Self, f64)]) -> Self {
        const NEARLY: f64 = 0.004;
        let current = current.clamp(Self::MIN, Self::MAX);
        let next = (current + by).clamp(Self::MIN, Self::MAX);
        let is_between = |fit: f64| {
            if by > 0.0 {
                fit > current + NEARLY && fit <= next + NEARLY
            } else {
                fit < current - NEARLY && fit >= next - NEARLY
            }
        };
        let crossed = fits.iter().filter(|(_, fit)| is_between(*fit));
        crossed
            .min_by(|(_, a), (_, b)| (a - current).abs().total_cmp(&(b - current).abs()))
            .map_or(Self::Scale(next), |(zoom, _)| *zoom)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn steps_stop_where_the_page_fits() {
        let fits = [(Zoom::FitWidth, 1.4), (Zoom::FitPage, 0.9)];
        assert_eq!(Zoom::step(0.8, 0.25, &fits), Zoom::FitPage);
        assert_eq!(Zoom::step(0.9, 0.25, &fits), Zoom::Scale(1.15));
        assert_eq!(Zoom::step(1.5, -0.25, &fits), Zoom::FitWidth);
        assert_eq!(Zoom::step(0.2, -0.25, &fits), Zoom::Scale(0.1));
        assert_eq!(Zoom::step(8.0, 0.25, &[]), Zoom::Scale(8.0));
    }
}
