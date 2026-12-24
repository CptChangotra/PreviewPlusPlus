//! The modes, and how keys become commands.
//!
//! * `commands` are the keys of Normal mode, `visual` those with a selection.
//! * `operators` wait for a motion, such as `d` in `dw`. `motions` say where that leads.
//! * `edits` change the text, `writing` begins and ends Insert mode.
//! * `cursor` moves the cursor, `searching` moves it to matches and back.

mod commands;
mod cursor;
mod edits;
mod motions;
mod operators;
mod searching;
mod visual;
mod writing;

use crate::{page::Page, text::Text};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Mode {
    #[default]
    Normal,
    Insert,
    Visual,
    VisualLine,
}

impl Mode {
    pub const fn is_visual(self) -> bool {
        matches!(self, Self::Visual | Self::VisualLine)
    }

    /// As it stands in the status bar.
    pub const fn title(self) -> &'static str {
        match self {
            Self::Normal => "NORMAL",
            Self::Insert => "INSERT",
            Self::Visual => "VISUAL",
            Self::VisualLine => "V-LINE",
        }
    }
}

/// A sign that was typed. Enter is `\r` and Backspace `\u{8}`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Key {
    pub sign: char,
    pub has_ctrl: bool,
}

impl Key {
    pub const fn plain(sign: char) -> Self {
        Self { sign, has_ctrl: false }
    }

    pub const fn ctrl(sign: char) -> Self {
        Self { sign, has_ctrl: true }
    }

    /// The keys with Ctrl that mean something here.
    pub fn is_command(self) -> bool {
        !self.has_ctrl || "rdufb".contains(self.sign)
    }
}

/// What `.` does again: the keys, and what was written after them.
#[derive(Clone, Debug)]
struct LastChange {
    keys: Vec<Key>,
    written: Option<String>,
}

/// Where the cursor and the selection were when `/` was typed.
#[derive(Clone, Copy, Debug)]
struct BeforeSearch {
    anchor: usize,
    cursor: usize,
    mode: Mode,
}

#[derive(Debug, Default)]
pub struct Vim {
    mode: Mode,
    /// What was typed of a command so far, such as `2d`.
    pending: String,
    anchor: usize,
    cursor: usize,
    /// The column that `j` and `k` return to after shorter lines.
    wanted_column: Option<usize>,
    /// The last of `f`, `F`, `t` and `T` with its letter.
    last_find: Option<(char, char)>,
    clipboard: String,
    /// What was copied in whole lines, for as long as it is on the clipboard.
    copied_lines: Option<String>,
    insert_start: usize,
    /// All keys of the current command.
    keys: Vec<Key>,
    last_change: Option<LastChange>,
    is_repeating: bool,
    has_changed: bool,
    /// `?` searches upwards, and then `n` does so too.
    searches_up: bool,
    before_search: Option<BeforeSearch>,
}

impl Vim {
    pub const fn mode(&self) -> Mode {
        self.mode
    }

    /// Where the block stands that is the cursor. While writing, the usual thin one is right.
    pub fn block(&self, page: &dyn Page) -> Option<usize> {
        let selection = page.selection();
        match self.mode {
            Mode::Insert => None,
            Mode::Visual | Mode::VisualLine => Some(self.cursor.min(page.text().len())),
            Mode::Normal => selection.is_empty().then_some(selection.start),
        }
    }

    /// Whether the key would paste. The clipboard can only be read in advance, see [`Vim::pastes`].
    pub fn wants_clipboard(&self, key: Key) -> bool {
        let is_paste = |key: &Key| !key.has_ctrl && matches!(key.sign, 'p' | 'P');
        let is_first = self.pending.chars().all(|sign| sign.is_ascii_digit());
        let repeats = || self.last_change.as_ref().is_some_and(|last| last.keys.iter().any(is_paste));
        self.mode != Mode::Insert && is_first && !key.has_ctrl && (is_paste(&key) || key.sign == '.' && repeats())
    }

    /// Tells what is on the clipboard now.
    pub fn pastes(&mut self, clipboard: String) {
        self.clipboard = clipboard;
    }

    /// Esc.
    pub fn escape(&mut self, page: &mut dyn Page) {
        match self.mode {
            Mode::Insert => self.finish_writing(page),
            Mode::Visual | Mode::VisualLine => self.leave_visual(page),
            Mode::Normal => {}
        }
        self.pending.clear();
        self.keys.clear();
    }

    /// The arrow keys and the like move as everywhere else.
    pub fn moves_otherwise(&mut self, page: &mut dyn Page) {
        if self.mode.is_visual() {
            self.leave_visual(page);
        }
        self.wanted_column = None;
    }

    /// A key outside of Insert mode, in which the editor itself writes.
    pub fn press(&mut self, page: &mut dyn Page, key: Key) {
        if self.mode == Mode::Insert {
            return;
        }
        self.take_selection(page);
        self.before_search = None;
        if self.pending.is_empty() {
            self.keys.clear();
            self.has_changed = false;
        }
        self.keys.push(key);
        if key.has_ctrl {
            self.pending.clear();
            self.ctrl_key(page, key.sign);
        } else {
            self.pending.push(key.sign);
            let command = self.pending.clone();
            if self.run(page, &command) {
                self.pending.clear();
            }
        }
        if self.pending.is_empty() && self.has_changed && self.mode != Mode::Insert && !self.is_repeating {
            self.last_change = Some(LastChange { keys: self.keys.clone(), written: None });
        }
    }

    /// Goes on from a selection that was made with the mouse or by the app.
    pub fn take_selection(&mut self, page: &dyn Page) {
        let (text, selection) = (Text(page.text()), page.selection());
        let is_known = match self.mode {
            Mode::Insert => true,
            Mode::Normal => false,
            Mode::Visual | Mode::VisualLine => selection == self.selected(text),
        };
        if is_known {
            return;
        }
        if selection.is_empty() {
            self.mode = Mode::Normal;
            self.cursor = text.clamp(selection.start);
        } else {
            self.mode = Mode::Visual;
            self.anchor = selection.start;
            self.cursor = text.before(selection.end);
        }
    }

    fn ctrl_key(&mut self, page: &mut dyn Page, sign: char) {
        match sign {
            'r' => {
                page.redo();
                self.settle(page);
            }
            'd' => self.scroll(page, 1.0, 0.5),
            'u' => self.scroll(page, -1.0, 0.5),
            'f' => self.scroll(page, 1.0, 0.9),
            'b' => self.scroll(page, -1.0, 0.9),
            _ => {}
        }
    }
}

/// Splits the count off a command, such as 12 from `12j`.
fn count(command: &str) -> (Option<usize>, &str) {
    let digits = command.len() - command.trim_start_matches(|sign: char| sign.is_ascii_digit()).len();
    // A zero at the start is a motion of its own.
    if digits == 0 || command.starts_with('0') {
        return (None, command);
    }
    let (count, rest) = command.split_at(digits);
    (Some(count.parse().map_or(9999, |count: usize| count.min(9999))), rest)
}

/// The first key of a command, and those behind it.
fn first(command: &str) -> Option<(char, &str)> {
    let mut signs = command.chars();
    signs.next().map(|sign| (sign, signs.as_str()))
}
