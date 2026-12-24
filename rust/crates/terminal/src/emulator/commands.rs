use super::{CursorShape, Emulator};
use crate::{Cell, Style, parser::Parameters};

/// Nothing on a screen is further away than this.
const FAR: usize = 100_000;
const MAX_TITLE: usize = 200;

impl Emulator {
    pub(super) fn reply(&mut self, text: &str) {
        self.replies.extend_from_slice(text.as_bytes());
    }

    pub(crate) fn control(&mut self, byte: u8) {
        match byte {
            0x07 => self.has_rung = true,
            0x08 => self.set_column(self.column.saturating_sub(1)),
            0x09 => self.tab(1),
            0x0A..=0x0C => {
                if self.modes.new_line {
                    self.column = 0;
                }
                self.line_feed();
                self.is_past_edge = false;
            }
            0x0D => self.set_column(0),
            0x0E => self.charset = 1,
            0x0F => self.charset = 0,
            _ => {}
        }
    }

    pub(crate) fn escape(&mut self, last: u8, intermediate: Option<u8>) {
        match (intermediate, last) {
            (Some(b'('), _) => self.draws_lines[0] = last == b'0',
            (Some(b')'), _) => self.draws_lines[1] = last == b'0',
            (Some(b'#'), b'8') => {
                let columns = self.columns;
                self.screen.iter_mut().for_each(|line| line.fill(0..columns, Cell::new('E', Style::default(), 1)));
            }
            (Some(_), _) => {}
            (None, b'7') => self.save_cursor(),
            (None, b'8') => self.restore_cursor(),
            (None, b'D') => self.line_feed(),
            (None, b'E') => {
                self.column = 0;
                self.line_feed();
            }
            (None, b'M') => self.reverse_line_feed(),
            (None, b'H') => {
                self.tab_stops.insert(self.column);
            }
            (None, b'c') => self.reset(),
            _ => {}
        }
    }

    pub(crate) fn csi(&mut self, last: u8, parameters: &Parameters, prefix: Option<u8>, intermediate: Option<u8>) {
        // Zero means the same as nothing.
        let number = |index: usize| parameters.get(index).map(|parts| parts[0].min(FAR)).filter(|value| *value > 0);
        let count = number(0).unwrap_or(1);
        let mode = number(0).unwrap_or(0);
        if let Some(intermediate) = intermediate {
            match (intermediate, last) {
                (b' ', b'q') => {
                    self.cursor_shape = match mode {
                        3 | 4 => CursorShape::Underline,
                        5 | 6 => CursorShape::Bar,
                        _ => CursorShape::Block,
                    }
                }
                (b'!', b'p') => self.soft_reset(),
                (b'$', b'p') if prefix == Some(b'?') => self.report_mode(mode),
                _ => {}
            }
            return;
        }
        if let Some(prefix) = prefix {
            match (prefix, last) {
                (b'?', b'h' | b'l') => parameters.iter().for_each(|mode| self.set_private_mode(mode[0], last == b'h')),
                (b'?', b'J') => self.erase_display(mode),
                (b'?', b'K') => self.erase_line(mode),
                (b'?', b'n') if mode == 6 => self.report_cursor("?"),
                (b'>', b'c') => self.reply("\x1B[>0;10;1c"),
                (b'>', b'q') => self.reply("\x1BP>|Preview++ 1\x1B\\"),
                _ => {}
            }
            return;
        }
        let is_in_region = (self.scroll_top..=self.scroll_bottom).contains(&self.row);
        match last {
            b'@' => self.insert_blanks(count),
            b'A' => self.move_rows(-(count as isize)),
            b'B' | b'e' => self.move_rows(count as isize),
            b'C' | b'a' => self.set_column(self.column + count),
            b'D' => self.set_column(self.column.saturating_sub(count)),
            b'E' => {
                self.move_rows(count as isize);
                self.set_column(0);
            }
            b'F' => {
                self.move_rows(-(count as isize));
                self.set_column(0);
            }
            b'G' | b'`' => self.set_column(count - 1),
            b'H' | b'f' => self.place(count - 1, number(1).unwrap_or(1) - 1),
            b'I' => self.tab(count),
            b'Z' => self.tab_back(count),
            b'J' => self.erase_display(mode),
            b'K' => self.erase_line(mode),
            b'L' if is_in_region => {
                self.scroll_down(count, self.row);
                self.column = 0;
            }
            b'M' if is_in_region => {
                self.scroll_up(count, self.row, false);
                self.column = 0;
            }
            b'P' => self.delete_characters(count),
            b'S' => self.scroll_up(count, self.scroll_top, true),
            b'T' => self.scroll_down(count, self.scroll_top),
            b'X' => self.erase(self.column..self.columns.min(self.column + count)),
            b'b' => self.repeat_last(count),
            b'c' => self.reply("\x1B[?62;22c"),
            b'd' => self.place(count - 1, self.column),
            b'g' if mode == 3 => self.tab_stops.clear(),
            b'g' => {
                self.tab_stops.remove(&self.column);
            }
            b'h' | b'l' => {
                for mode in parameters {
                    match mode[0] {
                        4 => self.modes.insert = last == b'h',
                        20 => self.modes.new_line = last == b'h',
                        _ => {}
                    }
                }
            }
            b'm' => self.set_style(parameters),
            b'n' if count == 5 => self.reply("\x1B[0n"),
            b'n' if count == 6 => self.report_cursor(""),
            b'r' => {
                let (top, bottom) = (count - 1, number(1).unwrap_or(self.rows).min(self.rows) - 1);
                if top < bottom {
                    (self.scroll_top, self.scroll_bottom) = (top, bottom);
                    self.place(0, 0);
                }
            }
            b's' => self.save_cursor(),
            b'u' => self.restore_cursor(),
            b't' if count == 18 => self.reply(&format!("\x1B[8;{};{}t", self.rows, self.columns)),
            _ => {}
        }
    }

    fn report_cursor(&mut self, prefix: &str) {
        let row = if self.modes.origin { self.row.saturating_sub(self.scroll_top) } else { self.row };
        self.reply(&format!("\x1B[{prefix}{};{}R", row + 1, self.column + 1));
    }

    pub(crate) fn osc(&mut self, text: &str) {
        let (code, body) = text.split_once(';').unwrap_or((text, ""));
        match code {
            "0" | "2" => self.title = body.chars().filter(|c| !c.is_control()).take(MAX_TITLE).collect(),
            "7" => self.working_directory = path_of(body),
            "10" if body == "?" => self.report_color(10, self.reported_foreground),
            "11" if body == "?" => self.report_color(11, self.reported_background),
            _ => {}
        }
    }

    fn report_color(&mut self, code: u8, (r, g, b): (u8, u8, u8)) {
        self.reply(&format!("\x1B]{code};rgb:{r:02x}{r:02x}/{g:02x}{g:02x}/{b:02x}{b:02x}\x1B\\"));
    }
}

/// `file://computer/a%20folder`
fn path_of(address: &str) -> Option<String> {
    let rest = address.strip_prefix("file://")?;
    let mut bytes = rest[rest.find('/')?..].bytes();
    let mut path = Vec::new();
    while let Some(byte) = bytes.next() {
        path.push(if byte == b'%' {
            let digits = [bytes.next()?, bytes.next()?];
            u8::from_str_radix(std::str::from_utf8(&digits).ok()?, 16).ok()?
        } else {
            byte
        });
    }
    String::from_utf8(path).ok()
}
