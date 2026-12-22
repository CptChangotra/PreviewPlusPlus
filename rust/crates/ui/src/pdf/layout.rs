//! Where each page sits in the scrolling area, in CSS pixels.

use model::{
    pdf::{PageSize, Point},
    session::{PdfLayout, Zoom},
};

/// CSS pixels per PDF point at 100%.
pub const NATURAL_SCALE: f64 = 96.0 / 72.0;
const MARGIN: f64 = 20.0;
const GAP: f64 = 14.0;
/// Pages are prepared this many screens before they come into view.
const AHEAD: f64 = 0.8;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Layout {
    pub pages: Vec<Placed>,
    pub width: f64,
    pub height: f64,
    /// CSS pixels per PDF point.
    pub scale: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Placed {
    pub index: usize,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// A scroll position that survives zooming and resizing.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Anchor {
    pub page: usize,
    /// How far down the page, from 0 to 1. Slightly negative in the gap above it.
    pub fraction: f64,
}

impl Layout {
    /// `current` matters only when a single page is shown at a time.
    pub fn new(sizes: &[PageSize], mode: PdfLayout, zoom: Zoom, viewport: (f64, f64), current: usize) -> Self {
        let indices: Vec<usize> = match mode {
            PdfLayout::Single => vec![current.min(sizes.len().saturating_sub(1))],
            PdfLayout::Continuous | PdfLayout::TwoPages => (0..sizes.len()).collect(),
        };
        let columns = if mode == PdfLayout::TwoPages { 2 } else { 1 };
        let rows: Vec<&[usize]> = indices.chunks(columns).collect();
        let row_width =
            |row: &[usize]| row.iter().filter_map(|&index| sizes.get(index)).map(|size| size.width).sum::<f64>();
        let row_height = |row: &[usize]| {
            row.iter().filter_map(|&index| sizes.get(index)).map(|size| size.height).fold(0.0, f64::max)
        };
        let gaps = |row: &[usize]| GAP * row.len().saturating_sub(1) as f64;

        let widest = rows.iter().map(|row| row_width(row)).fold(1.0, f64::max);
        let tallest = rows.iter().map(|row| row_height(row)).fold(1.0, f64::max);
        let fit_width = (viewport.0 - 2.0 * MARGIN - GAP * (columns - 1) as f64) / widest;
        let fit_page = fit_width.min((viewport.1 - 2.0 * MARGIN) / tallest);
        let scale = match zoom {
            Zoom::FitWidth => fit_width,
            Zoom::FitPage => fit_page,
            Zoom::Scale(factor) => factor * NATURAL_SCALE,
        }
        .clamp(0.05, 12.0);

        let width = rows.iter().map(|row| row_width(row) * scale + gaps(row) + 2.0 * MARGIN).fold(viewport.0, f64::max);
        let mut pages = Vec::with_capacity(indices.len());
        let mut y = MARGIN;
        for row in rows {
            let mut x = (width - row_width(row) * scale - gaps(row)) / 2.0;
            for &index in row {
                let Some(size) = sizes.get(index) else { continue };
                pages.push(Placed { index, x, y, width: size.width * scale, height: size.height * scale });
                x += size.width * scale + GAP;
            }
            y += row_height(row) * scale + GAP;
        }
        Self { pages, width, height: y - GAP + MARGIN, scale }
    }

    pub fn placed(&self, page: usize) -> Option<&Placed> {
        self.pages.iter().find(|placed| placed.index == page)
    }

    /// Pages in or near the visible part.
    pub fn visible(&self, top: f64, height: f64) -> Vec<usize> {
        let (from, to) = (top - height * AHEAD, top + height * (1.0 + AHEAD));
        self.pages.iter().filter(|page| page.y + page.height >= from && page.y <= to).map(|page| page.index).collect()
    }

    /// The page the reader is most likely looking at.
    pub fn page_at(&self, top: f64, height: f64) -> usize {
        let line = top + height / 3.0;
        self.pages.iter().take_while(|page| page.y <= line).last().or(self.pages.first()).map_or(0, |page| page.index)
    }

    /// The page under a position, and where on it.
    pub fn hit(&self, x: f64, y: f64) -> Option<(usize, Point)> {
        let is_inside =
            |page: &&Placed| x >= page.x && x <= page.x + page.width && y >= page.y && y <= page.y + page.height;
        self.pages.iter().find(is_inside).map(|page| (page.index, self.on_page(page, x, y)))
    }

    /// Like [`hit`](Self::hit), but between pages the closest one counts.
    pub fn nearest(&self, x: f64, y: f64) -> Option<(usize, Point)> {
        let outside = |value: f64, from: f64, length: f64| (from - value).max(value - from - length).max(0.0);
        let distance = |page: &Placed| outside(x, page.x, page.width) + outside(y, page.y, page.height);
        let page = self.pages.iter().min_by(|a, b| distance(a).total_cmp(&distance(b)))?;
        Some((page.index, self.on_page(page, x, y)))
    }

    /// A position in the coordinates of a certain page, kept on the page.
    pub fn point_on(&self, page: usize, x: f64, y: f64) -> Point {
        self.placed(page).map(|placed| self.on_page(placed, x, y)).unwrap_or_default()
    }

    fn on_page(&self, page: &Placed, x: f64, y: f64) -> Point {
        Point {
            x: (x - page.x).clamp(0.0, page.width) / self.scale,
            y: (y - page.y).clamp(0.0, page.height) / self.scale,
        }
    }

    pub fn anchor(&self, top: f64) -> Anchor {
        let page = self.pages.iter().take_while(|page| page.y - GAP <= top).last().or(self.pages.first());
        page.map_or(Anchor::default(), |page| Anchor {
            page: page.index,
            fraction: (top - page.y) / page.height.max(1.0),
        })
    }

    pub fn offset(&self, anchor: Anchor) -> f64 {
        self.placed(anchor.page).map_or(0.0, |page| page.y + anchor.fraction * page.height).max(0.0)
    }

    /// Where to scroll so that a page starts at the top.
    pub fn top_of(&self, page: usize) -> f64 {
        self.placed(page).map_or(0.0, |placed| (placed.y - GAP).max(0.0))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const A4: PageSize = PageSize { width: 600.0, height: 800.0 };
    const VIEW: (f64, f64) = (1240.0, 900.0);

    #[test]
    fn fits_the_width() {
        let layout = Layout::new(&[A4, A4], PdfLayout::Continuous, Zoom::FitWidth, VIEW, 0);
        assert_eq!(layout.scale, 2.0);
        assert_eq!((layout.pages[0].x, layout.pages[1].y), (20.0, 20.0 + 1600.0 + 14.0));
        assert_eq!(layout.width, 1240.0);
    }

    #[test]
    fn places_two_pages_side_by_side() {
        let layout = Layout::new(&[A4, A4, A4], PdfLayout::TwoPages, Zoom::Scale(0.75), VIEW, 0);
        assert_eq!(layout.scale, 1.0);
        assert_eq!(layout.pages[0].y, layout.pages[1].y);
        assert_eq!(layout.pages[1].x - layout.pages[0].x, 614.0);
        assert!(layout.pages[2].y > layout.pages[0].y);
    }

    #[test]
    fn shows_one_page_at_a_time() {
        let layout = Layout::new(&[A4, A4], PdfLayout::Single, Zoom::FitPage, VIEW, 1);
        assert_eq!(layout.pages.iter().map(|page| page.index).collect::<Vec<_>>(), [1]);
        assert!(layout.height <= VIEW.1 + 0.001);
    }

    #[test]
    fn the_reading_position_survives_zooming() {
        let sizes = [A4; 5];
        let before = Layout::new(&sizes, PdfLayout::Continuous, Zoom::FitWidth, VIEW, 0);
        let anchor = before.anchor(3_000.0);
        let after = Layout::new(&sizes, PdfLayout::Continuous, Zoom::Scale(0.5), VIEW, 0);
        let there = after.anchor(after.offset(anchor));
        assert!(there.page == anchor.page && (there.fraction - anchor.fraction).abs() < 1e-9);
    }

    #[test]
    fn finds_what_is_under_the_pointer() {
        let layout = Layout::new(&[A4, A4], PdfLayout::Continuous, Zoom::FitWidth, VIEW, 0);
        assert_eq!(layout.hit(120.0, 220.0), Some((0, Point { x: 50.0, y: 100.0 })));
        assert_eq!(layout.hit(5.0, 5.0), None);
        assert_eq!(layout.nearest(5.0, 5.0), Some((0, Point { x: 0.0, y: 0.0 })));
    }

    #[test]
    fn an_empty_document_does_not_crash() {
        let layout = Layout::new(&[], PdfLayout::Single, Zoom::FitWidth, (0.0, 0.0), 3);
        assert_eq!((layout.page_at(0.0, 10.0), layout.anchor(5.0)), (0, Anchor::default()));
    }
}
