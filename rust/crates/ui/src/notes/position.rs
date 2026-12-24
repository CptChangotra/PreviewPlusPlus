//! Which line is at the top of a note, and the way back there
//! (Swift: EditorScrollPosition in MarkdownNSTextView.swift).
//!
//! A line that is written knows its place. Of a rendered note only the headings do, so what lies
//! between two of them is estimated.

use super::{document::NoteDocument, editor::Editor};
use leptos::prelude::*;
use model::session::MarkdownMode;
use web_sys::{Element, HtmlElement};

/// A line, and how far down it is.
type Mark = (f64, f64);

/// The line at the top of what can be seen.
pub fn top_line(editor: Editor) -> Option<usize> {
    let scroller = scroller_of(editor)?;
    if untrack(|| editor.document.mode()) == MarkdownMode::Edit {
        return editor.top_line();
    }
    let page = editor.page.get_untracked()?;
    Some(line_at(&marks(editor.document, &page, &scroller), f64::from(scroller.scroll_top())))
}

/// Brings a line to the top, without moving the cursor.
pub fn scroll_to_line(editor: Editor, line: usize) {
    if untrack(|| editor.document.mode()) == MarkdownMode::Edit {
        return editor.scroll_to_line(line);
    }
    let (Some(page), Some(scroller)) = (editor.page.get_untracked(), scroller_of(editor)) else { return };
    scroller.set_scroll_top(offset_of(&marks(editor.document, &page, &scroller), line).round() as i32);
}

/// What scrolls, which depends on whether the note is written or read.
pub fn scroller_of(editor: Editor) -> Option<Element> {
    if untrack(|| editor.document.mode()) == MarkdownMode::Edit {
        editor.element()?.closest(".writing").ok()?
    } else {
        editor.page.get_untracked()?.closest(".reading").ok()?
    }
}

fn marks(document: NoteDocument, page: &HtmlElement, scroller: &Element) -> Vec<Mark> {
    let top = scroller.get_bounding_client_rect().top() - f64::from(scroller.scroll_top());
    // Text begins below what floats above it.
    let above = page.first_element_child().map_or(0.0, |first| first.get_bounding_client_rect().top() - top);
    let place = |slug: &str| {
        let heading = page.query_selector(&format!("[id=\"{}\"]", slug.replace(['"', '\\'], ""))).ok()??;
        Some((heading.get_bounding_client_rect().top() - top - above).max(0.0))
    };
    let mut marks = vec![(0.0, 0.0)];
    document.rendered.with_untracked(|note| {
        marks.extend(note.headings.iter().filter_map(|heading| Some((heading.line as f64, place(&heading.slug)?))));
    });
    let lines = document.text.with_untracked(|text| text.matches('\n').count() + 1);
    let end = page.last_element_child().map_or(0.0, |last| last.get_bounding_client_rect().bottom() - top - above);
    marks.push((lines as f64, end.max(0.0)));
    marks
}

fn line_at(marks: &[Mark], offset: f64) -> usize {
    between(marks.iter().map(|(line, place)| (*place, *line)), offset).floor() as usize
}

fn offset_of(marks: &[Mark], line: usize) -> f64 {
    between(marks.iter().copied(), line as f64)
}

/// Reads the value at `at` off the line through some points, which are in order.
fn between(mut points: impl Iterator<Item = (f64, f64)>, at: f64) -> f64 {
    let Some(mut before) = points.next() else { return 0.0 };
    for next in points {
        if next.0 > at {
            let share = (at - before.0).max(0.0) / (next.0 - before.0);
            return before.1 + share * (next.1 - before.1);
        }
        before = next;
    }
    before.1
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A heading in line 0, one in line 10 that is 500 down, and the end after 20 lines.
    const MARKS: [Mark; 4] = [(0.0, 0.0), (0.0, 0.0), (10.0, 500.0), (20.0, 700.0)];

    #[test]
    fn lines_lie_between_the_headings() {
        assert_eq!([0, 5, 10, 15, 99].map(|line| offset_of(&MARKS, line)), [0.0, 250.0, 500.0, 600.0, 700.0]);
        assert_eq!([0.0, 255.0, 500.0, 660.0, 9000.0].map(|offset| line_at(&MARKS, offset)), [0, 5, 10, 18, 20]);
        assert_eq!((line_at(&[], 5.0), offset_of(&[], 5)), (0, 0.0));
    }
}
