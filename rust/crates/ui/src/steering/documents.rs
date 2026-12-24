//! Documents without a cursor scroll, or turn their pages.

use crate::state::{App, OpenDocument};
use leptos::prelude::*;
use model::document::DocumentKind;
use web_sys::Element;

/// How far one step goes.
const STEP: f64 = 60.0;
/// So much stays on the screen, which makes the place easy to find again.
const OVERLAP: f64 = 40.0;
/// Enough for the number of any page, and too short to overflow.
const MAX_TYPED: usize = 6;

impl App {
    /// `12G` is three keys. What came before this one is in `typed`.
    pub(super) fn document_key(self, key: &str, has_ctrl: bool, typed: &str) -> bool {
        let Some(kind) = self.session.with_untracked(|session| session.focused().map(|pane| pane.kind)) else {
            return false;
        };
        let document = untrack(|| self.focused_document());
        let Some(document) = document.filter(|_| kind != DocumentKind::Graph) else { return false };
        let count = typed.trim_end_matches('g').parse::<usize>().ok();
        if has_ctrl {
            match key {
                "d" => scroll_screens(document, 0.5),
                "u" => scroll_screens(document, -0.5),
                "f" => scroll_screens(document, 1.0),
                "b" => scroll_screens(document, -1.0),
                _ => return false,
            }
            return true;
        }
        if typed.ends_with('g') {
            if key == "g" {
                go_to_end(document, false, count);
            }
            return true;
        }
        let find = document.find();
        let is_finding = find.is_some_and(|find| find.is_open.get_untracked());
        match key {
            "j" | "k" | "h" | "l" => step(document, key, count.unwrap_or(1)),
            "g" => self.steering.typed.set_value(format!("{typed}g")),
            "G" => go_to_end(document, true, count),
            "/" => match find {
                Some(find) => find.open(),
                None => return false,
            },
            "n" if is_finding => document.step_match(1),
            "N" if is_finding => document.step_match(-1),
            digit if is_count(digit, count.is_some()) => {
                self.steering.typed.set_value(typed.chars().chain(digit.chars()).take(MAX_TYPED).collect());
            }
            _ => return false,
        }
        true
    }
}

/// A zero alone is no count.
fn is_count(key: &str, has_count: bool) -> bool {
    key.len() == 1 && key.as_bytes()[0].is_ascii_digit() && (key != "0" || has_count)
}

fn step(document: OpenDocument, key: &str, count: usize) {
    let by = if matches!(key, "j" | "l") { count as isize } else { -(count as isize) };
    let is_vertical = matches!(key, "j" | "k");
    let distance = STEP * by as f64;
    match document {
        OpenDocument::Pdf(viewer) if !is_vertical || !viewer.is_continuous() => viewer.step_page(by),
        OpenDocument::Book(book) if !is_vertical => book.step(by),
        _ if is_vertical => drop(scroll(document, 0.0, distance)),
        _ => drop(scroll(document, distance, 0.0)),
    }
}

fn scroll_screens(document: OpenDocument, screens: f64) {
    let Some(page) = document.scroller() else { return };
    let height = (f64::from(page.client_height()) - OVERLAP).max(STEP);
    if !scroll(document, 0.0, height * screens)
        && let OpenDocument::Pdf(viewer) = document
    {
        viewer.step_page(if screens > 0.0 { 1 } else { -1 });
    }
}

/// The start or the end. A count is the number of a page.
fn go_to_end(document: OpenDocument, is_end: bool, count: Option<usize>) {
    if let OpenDocument::Pdf(viewer) = document {
        let current = viewer.view.with_untracked(|view| view.page);
        let last = untrack(|| viewer.document.page_count()).saturating_sub(1);
        let page = count.map_or(if is_end { last } else { 0 }, |number| number.saturating_sub(1)).min(last);
        if page != current || count.is_some() {
            return viewer.go_to(page);
        }
    }
    if let Some(page) = document.scroller() {
        page.set_scroll_top(if is_end { page.scroll_height() } else { 0 });
    }
}

/// Whether there was anything left to scroll to.
fn scroll(document: OpenDocument, right: f64, down: f64) -> bool {
    let Some(page) = document.scroller() else { return false };
    let place = |page: &Element| (page.scroll_left(), page.scroll_top());
    let before = place(&page);
    page.set_scroll_left(before.0 + right.round() as i32);
    page.set_scroll_top(before.1 + down.round() as i32);
    place(&page) != before
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn zero_only_continues_a_count() {
        assert!(is_count("1", false) && is_count("0", true));
        assert!(!is_count("0", false) && !is_count("G", true) && !is_count("F1", true));
    }
}
