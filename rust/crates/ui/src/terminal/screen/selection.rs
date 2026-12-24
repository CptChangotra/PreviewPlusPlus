//! Selecting text by dragging, by words and by lines.

use std::ops::Range;
use terminal::{Emulator, Position};

type Span = (Position, Position);

/// How much a drag selects at a time: a click selects characters, two clicks words, three lines.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Unit {
    Character,
    Word,
    Line,
}

impl Unit {
    pub const fn of_clicks(clicks: i32) -> Self {
        match clicks {
            ..=1 => Self::Character,
            2 => Self::Word,
            _ => Self::Line,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Selection {
    /// What the first click selected.
    anchor: Span,
    unit: Unit,
    pub start: Position,
    pub end: Position,
}

impl Selection {
    pub fn begin(at: Position, unit: Unit, screen: &Emulator) -> Self {
        let anchor = around(at, unit, screen);
        Self { anchor, unit, start: anchor.0, end: anchor.1 }
    }

    pub fn all(screen: &Emulator) -> Self {
        let start = Position { line: screen.first_line(), column: 0 };
        let end = Position { line: screen.last_line(), column: screen.columns() };
        Self { anchor: (start, end), unit: Unit::Character, start, end }
    }

    /// A click with Shift goes on from the end that is farther away.
    pub fn resumed(self, at: Position, unit: Unit) -> Self {
        let from = if at < self.start { self.end } else { self.start };
        Self { anchor: (from, from), unit, ..self }
    }

    pub fn extended(self, to: Position, screen: &Emulator) -> Self {
        let (start, end) = around(to, self.unit, screen);
        Self { start: start.min(self.anchor.0), end: end.max(self.anchor.1), ..self }
    }

    pub fn is_empty(&self) -> bool {
        self.start >= self.end
    }

    pub fn columns(&self, line: usize, columns: usize) -> Option<Range<usize>> {
        if self.is_empty() || line < self.start.line || line > self.end.line {
            return None;
        }
        let from = if line == self.start.line { self.start.column } else { 0 };
        let to = if line == self.end.line { self.end.column } else { columns };
        (from < to).then_some(from..to)
    }

    pub fn text(&self, screen: &Emulator) -> Option<String> {
        if self.is_empty() {
            return None;
        }
        Some(screen.text(self.start, self.end)).filter(|text| !text.is_empty())
    }
}

fn around(at: Position, unit: Unit, screen: &Emulator) -> Span {
    let columns = screen.columns();
    let span = |from, to| (Position { line: at.line, column: from }, Position { line: at.line, column: to });
    match unit {
        Unit::Character => (at, at),
        Unit::Line => span(0, columns),
        Unit::Word => {
            let is_word = |column: usize| {
                let Some(cell) = screen.line(at.line).map(|line| line.cell(column)) else { return false };
                let first = screen.text_of(cell).chars().next();
                cell.width == 0 || first.is_some_and(|c| c.is_alphanumeric() || "_-./~@+%#:".contains(c))
            };
            let here = at.column.min(columns.saturating_sub(1));
            if !is_word(here) {
                return span(here, here + 1);
            }
            let from = (0..here).rev().take_while(|column| is_word(*column)).last().unwrap_or(here);
            let to = (here..columns).take_while(|column| is_word(*column)).last().unwrap_or(here) + 1;
            span(from, to)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(line: usize, column: usize) -> Position {
        Position { line, column }
    }

    fn screen() -> Emulator {
        let mut screen = Emulator::new(20, 4);
        screen.feed(b"open src/main.rs:3 !\r\nsecond line");
        screen
    }

    #[test]
    fn dragging_selects_between_two_places() {
        let screen = screen();
        let selection = Selection::begin(at(0, 5), Unit::Character, &screen);
        assert!(selection.is_empty());
        assert_eq!(selection.extended(at(0, 8), &screen).text(&screen).as_deref(), Some("src"));
        let back = selection.extended(at(0, 0), &screen);
        assert_eq!(back.text(&screen).as_deref(), Some("open"));
        let lines = selection.extended(at(1, 6), &screen);
        assert_eq!((lines.columns(0, 20), lines.columns(1, 20)), (Some(5..20), Some(0..6)));
        assert_eq!(lines.columns(2, 20), None);
    }

    #[test]
    fn two_clicks_select_words_and_three_select_lines() {
        let screen = screen();
        let word = Selection::begin(at(0, 9), Unit::Word, &screen);
        assert_eq!(word.text(&screen).as_deref(), Some("src/main.rs:3"));
        assert_eq!(word.extended(at(0, 1), &screen).text(&screen).as_deref(), Some("open src/main.rs:3"));
        let line = Selection::begin(at(1, 3), Unit::of_clicks(3), &screen);
        assert_eq!(line.text(&screen).as_deref(), Some("second line"));
    }

    #[test]
    fn shift_moves_the_nearer_end() {
        let screen = screen();
        let word = Selection::begin(at(0, 9), Unit::Word, &screen);
        let after = word.resumed(at(1, 6), Unit::Character).extended(at(1, 6), &screen);
        assert_eq!((after.start, after.end), (at(0, 5), at(1, 6)), "{after:?}");
        let before = word.resumed(at(0, 0), Unit::Character).extended(at(0, 0), &screen);
        assert_eq!((before.start, before.end), (at(0, 0), at(0, 18)));
    }
}
