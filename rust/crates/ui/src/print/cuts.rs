//! Where a long sheet is cut into pages: between lines, and not inside of what belongs together
//! (Swift: `computePageSlices` in MarkdownPDFExporter.swift).

/// So far below a heading its text still belongs to it.
const NEAR_HEADING: f64 = 40.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Span {
    pub top: f64,
    pub bottom: f64,
}

/// What lies on the long sheet, and where.
#[derive(Clone, Debug, Default)]
pub struct Sheet {
    pub height: f64,
    /// Pieces of text on one line.
    pub lines: Vec<Span>,
    pub pictures: Vec<Span>,
    /// Rows, quotes, code: they stay whole if they fit on a page.
    pub blocks: Vec<Span>,
    pub headings: Vec<Span>,
}

impl Sheet {
    /// The parts of the sheet that go on pages with `room` for so many points.
    pub fn cut(self, room: f64) -> Vec<Span> {
        let fits = |span: &Span| span.bottom - span.top <= room;
        let lines = merged(self.lines);
        let headings = self.headings.into_iter().map(|heading| {
            let next = lines.iter().find(|line| line.top >= heading.bottom);
            let near = next.filter(|line| line.top - heading.bottom < NEAR_HEADING);
            Span { bottom: near.map_or(heading.bottom, |line| line.bottom), ..heading }
        });
        let blocks: Vec<Span> = self.blocks.into_iter().chain(headings).filter(fits).collect();
        let whole = merged(lines.iter().copied().chain(self.pictures.into_iter().filter(fits)).collect());
        let preferred = merged(whole.iter().copied().chain(blocks).collect());

        let mut pages = Vec::new();
        let mut top = 0.0;
        while top < self.height {
            let limit = self.height.min(top + room);
            let mut bottom = limit;
            if limit < self.height {
                // A block that is taller than a page can go on between its lines.
                let candidates = [break_before(&preferred, limit), break_before(&whole, limit)];
                bottom = candidates.into_iter().find(|cut| *cut > top + 0.5).unwrap_or(limit);
            }
            pages.push(Span { top, bottom });
            top = bottom;
        }
        pages
    }
}

/// Spans that overlap become one.
fn merged(mut spans: Vec<Span>) -> Vec<Span> {
    spans.sort_by(|a, b| a.top.total_cmp(&b.top));
    let mut merged: Vec<Span> = Vec::with_capacity(spans.len());
    for span in spans {
        match merged.last_mut() {
            Some(last) if last.bottom > span.top => last.bottom = last.bottom.max(span.bottom),
            _ => merged.push(span),
        }
    }
    merged
}

/// The last place up to `end` that cuts nothing in two.
fn break_before(spans: &[Span], end: f64) -> f64 {
    let after = spans.partition_point(|span| span.top < end);
    match after.checked_sub(1).map(|last| spans[last]) {
        Some(span) if span.bottom > end => span.top,
        _ => end,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spans(list: &[(f64, f64)]) -> Vec<Span> {
        list.iter().map(|(top, bottom)| Span { top: *top, bottom: *bottom }).collect()
    }

    fn cuts(sheet: Sheet) -> Vec<f64> {
        sheet.cut(100.0).into_iter().map(|page| page.bottom).collect()
    }

    #[test]
    fn no_line_is_cut_in_two() {
        let lines = spans(&[(0.0, 40.0), (50.0, 90.0), (95.0, 105.0), (100.0, 110.0), (190.0, 200.0)]);
        assert_eq!(cuts(Sheet { height: 210.0, lines, ..Sheet::default() }), [95.0, 190.0, 210.0]);
    }

    #[test]
    fn blocks_stay_whole_if_they_fit() {
        let lines = spans(&[(60.0, 70.0), (75.0, 85.0), (90.0, 99.0), (102.0, 110.0)]);
        let sheet = Sheet { height: 150.0, lines, blocks: spans(&[(58.0, 112.0)]), ..Sheet::default() };
        assert_eq!(cuts(sheet.clone()), [58.0, 150.0]);
        let tall = Sheet { blocks: spans(&[(20.0, 140.0)]), ..sheet };
        assert_eq!(cuts(tall), [100.0, 150.0], "too tall for a page, so it goes on between two lines");
    }

    #[test]
    fn a_heading_goes_to_the_next_page_with_its_text() {
        let lines = spans(&[(80.0, 90.0), (98.0, 108.0)]);
        let sheet = Sheet { height: 120.0, lines, headings: spans(&[(78.0, 92.0)]), ..Sheet::default() };
        assert_eq!(cuts(sheet), [78.0, 120.0]);
    }

    #[test]
    fn a_picture_that_is_too_tall_is_cut() {
        let sheet = Sheet { height: 250.0, pictures: spans(&[(0.0, 250.0)]), ..Sheet::default() };
        assert_eq!(cuts(sheet), [100.0, 200.0, 250.0]);
    }
}
