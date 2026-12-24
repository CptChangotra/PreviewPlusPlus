//! What is on the page, and which place there belongs to which letter.
//!
//! Swift: MarkdownEditorCoordinator+Live.swift, applyHighlighting in MarkdownEditorCoordinator.swift

use super::{Editor, Selected};
use crate::{
    browser::use_size,
    notes::{
        offsets::{to_bytes, to_units},
        rich, scroller_of,
    },
};
use leptos::prelude::*;
use live::{Note, Page, Row, View};
use model::{document::DocumentKind, settings::LineNumbers};
use std::{ops::Range, sync::Arc};
use wasm_bindgen::prelude::*;

/// Looking at longer texts with every key would be felt.
const MAX_STYLED: usize = 400_000;

#[wasm_bindgen(module = "/js/editor.js")]
extern "C" {
    #[wasm_bindgen(js_name = replaceRows)]
    fn replace_rows(
        editor: &web_sys::HtmlElement,
        start: usize,
        count: usize,
        rows: Vec<String>,
        before: i32,
        after: i32,
    );
    #[wasm_bindgen(js_name = setNumbers)]
    fn set_numbers(editor: &web_sys::HtmlElement, numbers: &[u32]);
    #[wasm_bindgen(js_name = readSelection)]
    fn read_selection(editor: &web_sys::HtmlElement) -> Vec<u32>;
    #[wasm_bindgen(js_name = writeSelection)]
    fn write_selection(editor: &web_sys::HtmlElement, anchor: &[u32], focus: &[u32]);
    #[wasm_bindgen(js_name = positionAt)]
    fn position_at(editor: &web_sys::HtmlElement, x: f64, y: f64) -> Vec<u32>;
    #[wasm_bindgen(js_name = replacedRange)]
    fn replaced_range(editor: &web_sys::HtmlElement, event: &web_sys::InputEvent) -> Vec<u32>;
    #[wasm_bindgen(js_name = caretBounds)]
    fn caret_bounds(editor: &web_sys::HtmlElement, position: &[u32]) -> Vec<f64>;
    #[wasm_bindgen(js_name = isAtEdge)]
    fn is_at_edge(editor: &web_sys::HtmlElement, position: &[u32], is_down: bool) -> bool;
    #[wasm_bindgen(js_name = revealCaret)]
    fn reveal_caret(editor: &web_sys::HtmlElement, position: &[u32]);
}

#[wasm_bindgen(module = "/js/typeset.js")]
extern "C" {
    /// Draws formulas and diagrams. What was drawn before appears at once.
    #[wasm_bindgen(js_name = dress)]
    fn dress(editor: &web_sys::HtmlElement, dark: bool);
}

#[derive(Default)]
pub struct Shown {
    pub rows: Vec<Row>,
    /// What the rows were drawn from.
    note: Option<Arc<Note>>,
}

impl Shown {
    fn row_at(&self, position: usize) -> usize {
        row_at(&self.rows, position)
    }
}

fn row_at(rows: &[Row], position: usize) -> usize {
    rows.partition_point(|row| row.range.start <= position).saturating_sub(1)
}

/// Around the cursor in window coordinates.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Caret {
    pub left: f64,
    pub top: f64,
    pub bottom: f64,
}

impl Editor {
    /// Reads the note again whenever its text changes.
    pub(super) fn keep_note(document: crate::notes::document::NoteDocument) -> Memo<Arc<Note>> {
        Memo::new(move |_| {
            let with_html = document.app.settings.with(|settings| settings.notes.render_html);
            let is_note = document.kind == DocumentKind::Markdown;
            Arc::new(document.text.with(|text| {
                if is_note && text.len() <= MAX_STYLED { Note::of(text, with_html) } else { Note::default() }
            }))
        })
    }

    pub fn has_focus(self) -> bool {
        let Some(host) = self.host.get_untracked() else { return false };
        document().active_element().is_some_and(|element| element.is_same_node(Some(host.as_ref())))
    }

    /// Puts on the page what has changed, for the current text, cursor and settings.
    pub(super) fn draw(self) {
        let Some(host) = self.host.get_untracked() else { return };
        // The browser is still busy with these elements.
        if self.is_composing.get_value() || self.press.with_value(Option::is_some) {
            return;
        }
        let page = untrack(|| self.sheet());
        self.blocks.ask(page.missing);
        let focus = self.selected.get_value().focus;
        let note = self.note.get_untracked();
        let is_changed = self.shown.try_update_value(|shown| {
            let (old, new) = (&shown.rows, &page.rows);
            let same = |(old, new): &(&Row, &Row)| old.html == new.html;
            let start = old.iter().zip(new).take_while(same).count();
            let most = old.len().min(new.len()) - start;
            let end = old.iter().rev().zip(new.iter().rev()).take(most).take_while(same).count();
            let is_changed = start + end < old.len().max(new.len());
            if is_changed {
                // If only the cursor went somewhere else, its line stays where it is on the screen.
                let is_same_text = shown.note.as_ref().is_some_and(|known| Arc::ptr_eq(known, &note));
                let row = |rows| if is_same_text { row_at(rows, focus) as i32 } else { -1 };
                let rows = new[start..new.len() - end].iter().map(|row| row.html.clone()).collect();
                replace_rows(&host, start, old.len() - end - start, rows, row(old), row(new));
            }
            shown.rows = page.rows;
            shown.note = Some(note);
            is_changed
        });
        if is_changed == Some(true) {
            dress(&host, self.document.app.is_dark.get_untracked());
            self.embeds.settle(self, &host);
        }
        self.number_lines(&host);
        if self.has_focus() {
            self.write_selection();
        }
        self.place_block();
    }

    /// What is on the page is no longer what was drawn, because the browser itself has changed it.
    pub(super) fn forget_page(self) {
        self.shown.update_value(|shown| shown.rows.iter_mut().for_each(|row| row.html.clear()));
    }

    fn sheet(self) -> Page {
        let marks = [self.math.marks.get(), self.match_marks()].concat();
        self.document.text.with(|text| match self.document.kind {
            DocumentKind::Markdown if text.len() <= MAX_STYLED => {
                let touched = if self.has_focus() { vec![self.selection()] } else { Vec::new() };
                let with_pictures = self.settings(|settings| settings.live_preview);
                self.blocks.known.with(|rendered| {
                    let view = View { touched: &touched, marks: &marks, rendered, with_pictures };
                    live::draw(text, &self.note.get(), &view)
                })
            }
            DocumentKind::Rtf => {
                let app = self.document.app;
                let font = |style: &rtf::Style| app.fonts.rich_css(&style.font, style.bold, style.italic);
                self.document.rich.runs.with(|runs| rich::page(text, runs, &marks, app.is_dark.get(), font))
            }
            DocumentKind::Json if text.len() <= MAX_STYLED => {
                live::plain(text, &highlight::code::spans("json", text), &marks)
            }
            _ => live::plain(text, &[], &marks),
        })
    }

    fn number_lines(self, host: &web_sys::HtmlElement) {
        let kind = self.settings(|settings| settings.line_numbers);
        if kind == LineNumbers::Off {
            return;
        }
        let cursor = self.document.cursor.get_untracked().filter(|_| kind == LineNumbers::Hybrid);
        let cursor = cursor.map(|cursor| self.vim_block().unwrap_or(cursor));
        let numbers: Vec<u32> = self.shown.with_value(|shown| {
            // "Hybrid" counts from the line with the cursor.
            let current = cursor.map(|cursor| shown.rows[shown.row_at(cursor)].line);
            let number = |row: &Row| match current {
                Some(current) if current != row.line => row.line.abs_diff(current) as u32,
                _ => row.line as u32 + 1,
            };
            shown.rows.iter().map(number).collect()
        });
        set_numbers(host, &numbers);
    }

    /// The row of a position, and the letters in front of it there as the browser counts them.
    pub fn place_of(self, position: usize) -> [u32; 2] {
        self.shown.with_value(|shown| {
            let index = shown.row_at(position);
            let Some(row) = shown.rows.get(index) else { return [0, 0] };
            let letters = self.document.text.with_untracked(|text| {
                let end = position.min(row.range.end).min(text.len());
                text.get(row.range.start..end).map_or(0, |before| to_units(before, before.len()))
            });
            [index as u32, letters]
        })
    }

    /// The position of a place on the page. In front of the sign of a list, there is nothing to write.
    fn position_of(self, place: &[u32]) -> Option<usize> {
        let &[index, letters] = place else { return None };
        let (range, signs) =
            self.shown.with_value(|shown| shown.rows.get(index as usize).map(|row| (row.range.clone(), row.signs)))?;
        let letters = self.document.text.with_untracked(|text| Some(to_bytes(text.get(range.clone())?, letters)))?;
        Some(range.start + letters.max(signs).min(range.len()))
    }

    fn write_selection(self) {
        let Some(host) = self.host.get_untracked() else { return };
        let selected = self.selected.get_value();
        write_selection(&host, &self.place_of(selected.anchor), &self.place_of(selected.focus));
        self.written.set_value(self.read_selection());
    }

    /// Whether the browser only repeats what it was told. Some places are not on the page, and then it
    /// names the one next to them.
    pub(super) fn is_echo(self, selected: Selected) -> bool {
        self.written.with_value(|written| *written == Some(selected))
    }

    pub fn element(self) -> Option<web_sys::HtmlElement> {
        self.host.get_untracked().map(Into::into)
    }

    /// Its width and height, for those who have to know when they change.
    pub fn size(self) -> Signal<(f64, f64)> {
        use_size(self.host)
    }

    /// How much of the text can be seen at once.
    pub fn height(self) -> f64 {
        scroller_of(self).map_or(0.0, |page| f64::from(page.client_height()))
    }

    /// A position behind the signs of a list, which nobody sees.
    pub fn after_signs(self, position: usize) -> usize {
        self.shown.with_value(|shown| {
            shown.rows.get(shown.row_at(position)).map_or(position, |row| position.max(row.range.start + row.signs))
        })
    }

    /// The position one row further up or down on the screen, which may be in the same line.
    pub fn row_beside(self, position: usize, is_down: bool) -> usize {
        let caret = self.caret_at(position);
        // From the middle of one row to the middle of the next.
        let step = (caret.bottom - caret.top) * 1.3;
        let middle = (caret.top + caret.bottom) / 2.0;
        let found = self.position_at(caret.left, if is_down { middle + step } else { middle - step });
        let is_further = |found: &usize| if is_down { *found > position } else { *found < position };
        found.filter(is_further).unwrap_or(position)
    }

    pub(super) fn read_selection(self) -> Option<Selected> {
        let places = read_selection(&*self.host.get_untracked()?);
        let (anchor, focus) = places.split_at_checked(2)?;
        Some(Selected { anchor: self.position_of(anchor)?, focus: self.position_of(focus)? })
    }

    /// The letter at a point of the window.
    pub(super) fn position_at(self, x: f64, y: f64) -> Option<usize> {
        self.position_of(&position_at(&*self.host.get_untracked()?, x, y))
    }

    /// What the browser wants to put something else in place of, such as a misspelt word.
    pub(super) fn replaced_range(self, event: &web_sys::InputEvent) -> Option<Range<usize>> {
        let places = replaced_range(&*self.host.get_untracked()?, event);
        let (start, end) = places.split_at_checked(2)?;
        Some(self.position_of(start)?..self.position_of(end)?)
    }

    /// The row an element is in.
    /// The position in the text of what a rendered block shows.
    pub fn start_of_block(self, element: &web_sys::Element) -> Option<usize> {
        let block = element.closest("[data-at]").ok()??;
        let (row, letters) = (self.row_of(&block)?, block.get_attribute("data-at")?.parse().ok()?);
        self.document
            .text
            .with_untracked(|text| Some(row.range.start + to_bytes(text.get(row.range.clone())?, letters)))
    }

    pub(super) fn row_of(self, element: &web_sys::Element) -> Option<Row> {
        let host = self.host.get_untracked()?;
        let mut row = element.clone();
        while !row.parent_element()?.is_same_node(Some(host.as_ref())) {
            row = row.parent_element()?;
        }
        let index = crate::browser::children(&host).iter().position(|child| *child == row)?;
        self.shown.with_value(|shown| shown.rows.get(index).cloned())
    }

    /// Where to go from the cursor to get into something that stands for several lines. The browser would skip it.
    pub(super) fn beside(self, is_down: bool, is_vertical: bool) -> Option<usize> {
        let host = self.host.get_untracked()?;
        let focus = self.selected.get_value().focus;
        let place = self.place_of(focus);
        let is_there = if is_vertical { is_at_edge(&host, &place, is_down) } else { true };
        self.shown.with_value(|shown| {
            let index = shown.row_at(focus);
            let row = shown.rows.get(index)?;
            let is_at_end = if is_down { focus >= row.range.end } else { focus <= row.range.start + row.signs };
            let next = shown.rows.get(if is_down { index + 1 } else { index.checked_sub(1)? })?;
            let is_wanted = next.is_block && is_there && (is_vertical || is_at_end);
            is_wanted.then_some(if is_down { next.range.start } else { next.range.end })
        })
    }

    /// Where a position is in the window.
    pub fn caret_at(self, position: usize) -> Caret {
        let Some(host) = self.host.get_untracked() else { return Caret::default() };
        match caret_bounds(&host, &self.place_of(position))[..] {
            [left, top, bottom] => Caret { left, top, bottom },
            _ => Caret::default(),
        }
    }

    /// Scrolls as far as needed to see the cursor.
    pub(super) fn reveal(self) {
        if let Some(host) = self.host.get_untracked().filter(|_| self.has_focus()) {
            reveal_caret(&host, &self.place_of(self.selected.get_value().focus));
        }
    }

    /// Scrolls to a line without touching the cursor.
    pub fn reveal_line(self, line: usize) {
        self.bring(line, web_sys::ScrollLogicalPosition::Center);
    }

    /// Scrolls until a line is the first one below the pills.
    pub fn scroll_to_line(self, line: usize) {
        self.bring(line, web_sys::ScrollLogicalPosition::Start);
    }

    fn bring(self, line: usize, to: web_sys::ScrollLogicalPosition) {
        let index = self.shown.with_value(|shown| shown.rows.partition_point(|row| row.line <= line).saturating_sub(1));
        let row = self.host.get_untracked().and_then(|host| host.children().item(index as u32));
        if let Some(row) = row {
            let place = web_sys::ScrollIntoViewOptions::new();
            place.set_block(to);
            row.scroll_into_view_with_scroll_into_view_options(&place);
        }
    }

    /// The first line that can be read below the pills.
    pub fn top_line(self) -> Option<usize> {
        let rows = self.host.get_untracked()?.children();
        let margin = |row: &web_sys::Element| crate::browser::style_value(row, "scroll-margin-top");
        let below = rows.item(0).and_then(|row| margin(&row).trim_end_matches("px").parse::<f64>().ok()).unwrap_or(0.0);
        let top = self.host.get_untracked()?.closest(".writing").ok()??.get_bounding_client_rect().top() + below;
        // Lines follow each other, so half of them can be left out each time.
        let (mut from, mut to) = (0, rows.length());
        while from < to {
            let middle = (from + to) / 2;
            let is_above = rows.item(middle).is_some_and(|row| row.get_bounding_client_rect().bottom() <= top + 1.0);
            if is_above { from = middle + 1 } else { to = middle }
        }
        self.shown.with_value(|shown| shown.rows.get(from as usize).map(|row| row.line))
    }
}
