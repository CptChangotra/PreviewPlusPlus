//! How large a character is, and which one lies where.

use super::boxes::Area;
use web_sys::CanvasRenderingContext2d;

const TOP: f64 = 4.0;
const LEFT: f64 = 12.0;
const BOTTOM: f64 = 8.0;
const RIGHT: f64 = 4.0;
/// Beside the text.
pub const SCROLLBAR: f64 = 10.0;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Metrics {
    pub width: f64,
    pub height: f64,
    /// From the top of a line.
    pub baseline: f64,
    pub font_size: f64,
    family: String,
}

impl Metrics {
    pub fn measure(pen: &CanvasRenderingContext2d, family: String, font_size: f64, pixel_ratio: f64) -> Self {
        let mut metrics = Self { font_size, family, ..Self::default() };
        pen.set_font(&metrics.font(false, false));
        let (advance, above, below) = pen.measure_text("M").map_or((0.0, 0.0, 0.0), |text| {
            (text.width(), text.font_bounding_box_ascent(), text.font_bounding_box_descent())
        });
        // Whole pixels, so that all columns look the same.
        metrics.width = ((advance.max(1.0) * pixel_ratio).round() / pixel_ratio).max(1.0);
        metrics.height = (above + below).ceil().max(font_size) + 2.0;
        metrics.baseline = above.ceil() + 1.0;
        metrics
    }

    pub fn font(&self, bold: bool, italic: bool) -> String {
        let (slant, weight) = (if italic { "italic " } else { "" }, if bold { "bold " } else { "" });
        format!("{slant}{weight}{}px {}", self.font_size, self.family)
    }

    /// The columns and rows that fit into a view of this size.
    pub fn grid(&self, (width, height): (f64, f64)) -> (usize, usize) {
        let columns = (width - LEFT - RIGHT - SCROLLBAR) / self.width;
        let rows = (height - TOP - BOTTOM) / self.height;
        ((columns as usize).max(2), (rows as usize).max(1))
    }

    /// Where `columns` characters go.
    pub fn area(&self, column: usize, row: usize, columns: usize) -> Area {
        Area {
            left: LEFT + column as f64 * self.width,
            top: TOP + row as f64 * self.height,
            width: columns as f64 * self.width,
            height: self.height,
        }
    }

    /// The column and row at a point, which can lie outside of the grid.
    pub fn at(&self, (x, y): (f64, f64)) -> (f64, f64) {
        ((x - LEFT) / self.width, (y - TOP) / self.height)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_grid_fills_the_view() {
        let metrics = Metrics { width: 8.0, height: 16.0, ..Metrics::default() };
        assert_eq!(metrics.grid((666.0, 396.0)), (80, 24));
        assert_eq!(metrics.grid((1.0, 1.0)), (2, 1));
        let area = metrics.area(2, 3, 1);
        assert_eq!((area.left, area.top), (28.0, 52.0));
        assert_eq!(metrics.at((28.0, 60.0)), (2.0, 3.5));
    }
}
