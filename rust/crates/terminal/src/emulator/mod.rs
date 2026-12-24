//! The screen of an xterm-compatible terminal (Swift: TerminalEmulator.swift).
//!
//! * `printing` puts characters on the grid, `cursor` moves around on it.
//! * `commands` reads control sequences, `modes` and `styles` those that change how things work or look.
//! * `erasing` scrolls and clears, `resizing` lets the text flow again.

mod commands;
mod cursor;
mod erasing;
mod modes;
mod printing;
mod resizing;
mod styles;
#[cfg(test)]
mod tests;

pub use modes::{CursorShape, Modes, MouseMode};

use crate::{Cell, Line, Style, parser::Parser};
use cursor::SavedCursor;
use std::collections::{BTreeSet, HashMap, VecDeque};

/// Lines that are kept above the screen.
pub const SCROLLBACK: usize = 5000;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Position {
    /// Counted from the first line ever printed, so it stays put while output scrolls.
    pub line: usize,
    pub column: usize,
}

#[derive(Clone, Debug)]
pub struct Emulator {
    columns: usize,
    rows: usize,
    screen: Vec<Line>,
    scrollback: VecDeque<Line>,
    /// Lines that have left the scrollback so far.
    dropped: usize,
    /// Text of several characters that share a cell.
    clusters: Vec<String>,
    cluster_codes: HashMap<String, u32>,

    row: usize,
    column: usize,
    /// The last column is full. The next character begins a new line, if there is one.
    is_past_edge: bool,
    scroll_top: usize,
    scroll_bottom: usize,
    tab_stops: BTreeSet<usize>,
    style: Style,
    /// Whether G0 and G1 are the line-drawing set, and which of them is in use.
    draws_lines: [bool; 2],
    charset: usize,
    saved: SavedCursor,
    last_character: Option<char>,
    joins_next: bool,

    modes: Modes,
    is_cursor_visible: bool,
    cursor_shape: CursorShape,
    /// The shell's screen while an editor or pager draws on the second one.
    shell: Option<(Vec<Line>, SavedCursor)>,
    is_synchronizing: bool,

    title: String,
    working_directory: Option<String>,
    parser: Parser,
    replies: Vec<u8>,
    has_rung: bool,
    /// What a program is told when it asks for the colours, so it can pick a light or dark theme.
    reported_foreground: (u8, u8, u8),
    reported_background: (u8, u8, u8),
}

/// What a program's output asks for besides changing the screen.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Effects {
    /// Answers to its questions, to be sent back.
    pub replies: Vec<u8>,
    pub bell: bool,
}

impl Emulator {
    pub fn new(columns: usize, rows: usize) -> Self {
        let (columns, rows) = (columns.max(2), rows.max(1));
        Self {
            columns,
            rows,
            screen: vec![Line::default(); rows],
            scrollback: VecDeque::new(),
            dropped: 0,
            clusters: Vec::new(),
            cluster_codes: HashMap::new(),
            row: 0,
            column: 0,
            is_past_edge: false,
            scroll_top: 0,
            scroll_bottom: rows - 1,
            tab_stops: cursor::usual_tab_stops(),
            style: Style::default(),
            draws_lines: [false; 2],
            charset: 0,
            saved: SavedCursor::default(),
            last_character: None,
            joins_next: false,
            modes: Modes::default(),
            is_cursor_visible: true,
            cursor_shape: CursorShape::Block,
            shell: None,
            is_synchronizing: false,
            title: String::new(),
            working_directory: None,
            parser: Parser::default(),
            replies: Vec::new(),
            has_rung: false,
            reported_foreground: (0xD4, 0xD4, 0xD4),
            reported_background: (0x1E, 0x1E, 0x1E),
        }
    }

    /// Applies what a program has printed.
    pub fn feed(&mut self, bytes: &[u8]) -> Effects {
        // Taken out while it runs: it calls back into this value.
        let mut parser = std::mem::take(&mut self.parser);
        for &byte in bytes {
            parser.consume(byte, self);
        }
        self.parser = parser;
        Effects { replies: std::mem::take(&mut self.replies), bell: std::mem::take(&mut self.has_rung) }
    }

    pub const fn columns(&self) -> usize {
        self.columns
    }

    pub const fn rows(&self) -> usize {
        self.rows
    }

    pub const fn modes(&self) -> Modes {
        self.modes
    }

    /// Row and column of the cursor on the screen, unless a program hides it.
    pub fn cursor(&self) -> Option<(usize, usize)> {
        self.is_cursor_visible.then_some((self.row, self.column))
    }

    pub const fn cursor_shape(&self) -> CursorShape {
        self.cursor_shape
    }

    /// Whether an editor or pager has the screen for itself.
    pub const fn is_alternate(&self) -> bool {
        self.shell.is_some()
    }

    /// Whether a program is partway through a redraw.
    pub const fn is_synchronizing(&self) -> bool {
        self.is_synchronizing
    }

    /// What the running program calls its window.
    pub fn title(&self) -> &str {
        &self.title
    }

    pub fn working_directory(&self) -> Option<&str> {
        self.working_directory.as_deref()
    }

    pub fn report_colors(&mut self, foreground: (u8, u8, u8), background: (u8, u8, u8)) {
        (self.reported_foreground, self.reported_background) = (foreground, background);
    }

    /// How many lines there are above the screen.
    pub fn history(&self) -> usize {
        self.scrollback.len()
    }

    pub const fn first_line(&self) -> usize {
        self.dropped
    }

    /// The number of the first line of the live screen.
    pub fn screen_start(&self) -> usize {
        self.dropped + self.scrollback.len()
    }

    pub fn last_line(&self) -> usize {
        self.screen_start() + self.rows - 1
    }

    /// None for lines that are gone or not there yet.
    pub fn line(&self, number: usize) -> Option<&Line> {
        let index = number.checked_sub(self.dropped)?;
        self.scrollback.get(index).or_else(|| self.screen.get(index - self.scrollback.len()))
    }

    pub fn text_of(&self, cell: Cell) -> String {
        match cell.cluster() {
            Some(index) => self.clusters.get(index).cloned().unwrap_or_else(|| " ".into()),
            None => cell.character().filter(|character| *character != '\0').unwrap_or(' ').into(),
        }
    }

    /// Text from `start` up to, not including, `end`. Lines that only wrapped are joined again.
    pub fn text(&self, start: Position, end: Position) -> String {
        let mut result = String::new();
        if start >= end {
            return result;
        }
        for number in start.line.max(self.first_line())..=end.line.min(self.last_line()) {
            let Some(line) = self.line(number) else { continue };
            let is_last = number == end.line;
            let from = if number == start.line { start.column } else { 0 };
            let to = if is_last { end.column.min(self.columns) } else { self.columns };
            let cells = (from..to).map(|column| line.cell(column)).filter(|cell| cell.width != 0);
            let part: String = cells.map(|cell| self.text_of(cell)).collect();
            let goes_on = line.wraps && !is_last;
            result += if goes_on { &part } else { part.trim_end_matches(' ') };
            if !is_last && !goes_on {
                result.push('\n');
            }
        }
        result
    }

    /// Everything on the live screen.
    pub fn screen_text(&self) -> String {
        let start = Position { line: self.screen_start(), column: 0 };
        self.text(start, Position { line: self.last_line(), column: self.columns })
    }
}
