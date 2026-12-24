//! Turns a note into HTML, one element for each line.
//!
//! What stands in the elements is exactly the source, so that positions on the page and in the text
//! can be turned into each other. Whatever is not text says so itself: an element with a
//! `data-length` stands for that many letters, however it looks.

mod blocks;
mod lines;
mod table;
mod words;

use crate::{Note, parse::Kind};
use highlight::{Mark, Span, to_html_lines};
use std::{collections::HashMap, ops::Range};
use words::Item;

/// What matters for how a note looks, besides its text.
pub struct View<'a> {
    /// Where the source is wanted: what the cursor or the selection touches.
    pub touched: &'a [Range<usize>],
    pub marks: &'a [Mark],
    /// The HTML of boxes, pictures and the like, by their source.
    pub rendered: &'a HashMap<String, String>,
    /// Whether pictures and embedded documents are shown below their source.
    pub with_pictures: bool,
}

/// An element on the page: a line of the text, or something that stands for several.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Row {
    /// The source, without the last line break.
    pub range: Range<usize>,
    /// The first line, counted from zero.
    pub line: usize,
    /// So many bytes at its start are never seen, such as the sign of a list. The cursor goes behind them.
    pub signs: usize,
    /// Whether it shows something in place of its source.
    pub is_block: bool,
    pub html: String,
}

#[derive(Debug, Default)]
pub struct Page {
    pub rows: Vec<Row>,
    /// Sources whose HTML is not known yet.
    pub missing: Vec<String>,
}

/// How a line looks as a whole.
#[derive(Clone, Default)]
struct Look {
    classes: Vec<&'static str>,
    /// More attributes for its element.
    attributes: String,
    signs: usize,
    /// What comes before the words and behind them, without being part of the text.
    before: String,
    after: String,
}

/// Something in place of whole lines.
struct Block {
    lines: Range<usize>,
    class: &'static str,
    /// Where the cursor goes on a click.
    target: usize,
    html: String,
}

struct Sheet<'a> {
    text: &'a str,
    note: &'a Note,
    view: &'a View<'a>,
    looks: Vec<Look>,
    items: Vec<Vec<Item>>,
    blocks: Vec<Block>,
    missing: Vec<String>,
}

/// Draws a note that was read from the same `text`.
pub fn draw(text: &str, note: &Note, view: &View<'_>) -> Page {
    let count = note.lines.len();
    let mut sheet = Sheet {
        text,
        note,
        view,
        looks: vec![Look::default(); count],
        items: vec![Vec::new(); count],
        blocks: Vec::new(),
        missing: Vec::new(),
    };
    for part in &note.parts {
        let is_touched =
            view.touched.iter().any(|range| range.start <= part.touch.end && part.touch.start <= range.end);
        sheet.part(part, is_touched);
    }
    for (range, class) in view.marks {
        sheet.add(range.clone(), Item::class(class));
    }
    sheet.finish()
}

/// Draws text that is no note, such as JSON.
pub fn plain(text: &str, spans: &[Span], marks: &[Mark]) -> Page {
    let mut start = 0;
    let lines = text.split('\n').zip(to_html_lines(text, spans, marks)).enumerate();
    let rows = lines.map(|(line, (source, html))| {
        let range = start..start + source.len();
        start = range.end + 1;
        let html = format!("<div class=\"line\">{html}{}</div>", words::end_of(source));
        Row { range, line, signs: 0, is_block: false, html }
    });
    Page { rows: rows.collect(), missing: Vec::new() }
}

impl Sheet<'_> {
    fn finish(mut self) -> Page {
        self.blocks.sort_by_key(|block| block.lines.start);
        let mut blocks = std::mem::take(&mut self.blocks).into_iter().peekable();
        let mut rows = Vec::with_capacity(self.note.lines.len());
        let mut line = 0;
        while line < self.note.lines.len() {
            let row = match blocks.next_if(|block| block.lines.start == line) {
                Some(block) => self.block_row(&block),
                None => self.line_row(line),
            };
            line = self.note.line_at(row.range.end) + 1;
            while blocks.next_if(|block| block.lines.start < line).is_some() {}
            rows.push(row);
        }
        Page { rows, missing: self.missing }
    }

    fn block_row(&self, block: &Block) -> Row {
        let range = self.line(block.lines.start).start..self.line(block.lines.end - 1).end;
        let units = |range| words::units(&self.text[range]);
        let html = format!(
            "<div class=\"block {}\" contenteditable=\"false\" data-length=\"{}\" data-at=\"{}\">{}</div>",
            block.class,
            units(range.clone()),
            units(range.start..block.target.clamp(range.start, range.end)),
            block.html
        );
        Row { range, line: block.lines.start, signs: 0, is_block: true, html }
    }

    fn line_row(&mut self, line: usize) -> Row {
        let range = self.line(line);
        let source = &self.text[range.clone()];
        let look = std::mem::take(&mut self.looks[line]);
        let words = words::to_html(source, std::mem::take(&mut self.items[line]), true);
        let class = std::iter::once("line").chain(look.classes).collect::<Vec<_>>().join(" ");
        let html = format!(
            "<div class=\"{class}\"{}>{}{words}{}{}</div>",
            look.attributes,
            look.before,
            words::end_of(source),
            look.after,
        );
        Row { range, line, signs: look.signs, is_block: false, html }
    }

    /// A line of the text, without its line break.
    fn line(&self, line: usize) -> Range<usize> {
        let end = self.note.lines.get(line + 1).map_or(self.text.len(), |next| next - 1);
        self.note.lines[line]..end
    }

    /// The lines that `range` touches.
    fn lines(&self, range: &Range<usize>) -> Range<usize> {
        self.note.line_at(range.start)..self.note.line_at(range.end) + 1
    }

    /// Adds something to all lines it is in.
    fn add(&mut self, range: Range<usize>, item: Item) {
        if range.is_empty() || range.end > self.text.len() {
            return;
        }
        for line in self.lines(&range) {
            let whole = self.line(line);
            let start = range.start.max(whole.start) - whole.start;
            let end = range.end.min(whole.end).saturating_sub(whole.start);
            if start < end {
                self.items[line].push(Item { range: start..end, ..item.clone() });
            }
        }
    }

    fn class(&mut self, line: usize, class: &'static str) {
        self.looks[line].classes.push(class);
    }
}

/// The words of a cell or a similar place where nothing is ever edited.
fn words_only(text: &str) -> String {
    let note = Note::of_words(text);
    let view = View { touched: &[], marks: &[], rendered: &HashMap::new(), with_pictures: false };
    let mut sheet = Sheet {
        text,
        note: &note,
        view: &view,
        looks: vec![Look::default()],
        items: vec![Vec::new()],
        blocks: Vec::new(),
        missing: Vec::new(),
    };
    for part in note.parts.iter().filter(|part| !matches!(part.kind, Kind::Picture)) {
        sheet.word(part, false);
    }
    words::to_html(text, std::mem::take(&mut sheet.items[0]), false)
}

#[cfg(test)]
#[expect(clippy::single_range_in_vec_init, reason = "a list with one cursor is meant")]
mod tests;
