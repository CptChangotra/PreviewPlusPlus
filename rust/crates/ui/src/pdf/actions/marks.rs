//! Marking selected words.

use super::{SelectedPage, color_of};
use crate::pdf::viewer::{Draft, Viewer};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, InkColor, MarkupStyle, PdfEdit, Rect};

impl Viewer {
    /// Highlighting what is highlighted already takes the marks away.
    pub fn mark_selection(self, style: MarkupStyle, color: InkColor) {
        let pages = untrack(|| self.selected_text());
        self.selection.set(None);
        let known = if style == MarkupStyle::Highlight { self.highlights_on(&pages) } else { Vec::new() };
        if !known.is_empty() {
            return self.document.edit(PdfEdit::RemoveAnnotations { ids: known });
        }
        let marks = pages.into_iter().map(|SelectedPage { page, lines, text }| {
            let shape = AnnotationShape::Markup { style, lines, text };
            Self::adding(Draft::new(page, color_of(style, color), shape))
        });
        self.save_all(marks.collect());
    }

    fn highlights_on(self, pages: &[SelectedPage]) -> Vec<String> {
        self.document.annotations.with_untracked(|all| {
            let covered = all.iter().filter(|annotation| {
                let AnnotationShape::Markup { style: MarkupStyle::Highlight, lines, .. } = &annotation.shape else {
                    return false;
                };
                let mut selected =
                    pages.iter().filter(|page| page.page == annotation.page).flat_map(|page| &page.lines);
                selected.any(|line| lines.iter().any(|known| is_same_line(known, line)))
            });
            covered.map(|annotation| annotation.id.clone()).collect()
        })
    }
}

/// Whether two marks touch. The lines above and below may overlap a little.
fn is_same_line(a: &Rect, b: &Rect) -> bool {
    let shared = |start: f64, end: f64, other: f64, other_end: f64| end.min(other_end) - start.max(other);
    let height = shared(a.y, a.bottom(), b.y, b.bottom());
    shared(a.x, a.right(), b.x, b.right()) > 0.5 && height > 0.4 * a.height.min(b.height)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn neighbouring_lines_are_not_the_same() {
        let line = Rect { x: 50.0, y: 100.0, width: 200.0, height: 14.0 };
        assert!(is_same_line(&line, &Rect { x: 240.0, y: 101.0, ..line }));
        assert!(!is_same_line(&line, &Rect { y: 111.0, ..line }));
        assert!(!is_same_line(&line, &Rect { x: 250.0, ..line }));
    }
}
