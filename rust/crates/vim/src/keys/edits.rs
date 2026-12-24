//! Changing the text.

use super::Vim;
use crate::{page::Page, text::Text};
use std::ops::Range;

/// What `>` puts in front of a line.
const INDENT: &str = "  ";

impl Vim {
    /// The letters from the cursor on, up to the end of the line.
    pub(super) fn letters(&self, page: &dyn Page, count: usize) -> Range<usize> {
        let text = Text(page.text());
        let end = text.line(self.cursor).end;
        self.cursor..(0..count).fold(self.cursor, |place, _| if place < end { text.after(place) } else { place })
    }

    pub(super) fn replace(&mut self, page: &mut dyn Page, range: Range<usize>, new: &str) {
        if range.is_empty() && new.is_empty() {
            return;
        }
        if !page.is_writable() {
            return page.refuse();
        }
        let start = range.start;
        page.replace(range, new, start);
        self.has_changed = true;
    }

    pub(super) fn copy(&mut self, page: &mut dyn Page, range: Range<usize>, is_linewise: bool) {
        if range.is_empty() {
            return;
        }
        let mut copied = page.text()[range.clone()].to_owned();
        if is_linewise && !copied.ends_with('\n') {
            copied.push('\n');
        }
        self.copied_lines = is_linewise.then(|| copied.clone());
        page.copy(&copied, range);
        self.clipboard = copied;
    }

    pub(super) fn delete(&mut self, page: &mut dyn Page, range: Range<usize>, is_linewise: bool) {
        if range.is_empty() {
            return;
        }
        self.copy(page, range.clone(), is_linewise);
        let text = page.text();
        // The last line has no line break of its own, so it takes the one in front of it.
        let is_last = is_linewise && range.end == text.len() && range.start > 0 && !text.ends_with('\n');
        self.replace(page, range.start - usize::from(is_last)..range.end, "");
        let text = Text(page.text());
        let start = range.start.min(text.len());
        let place = if is_linewise { text.first_letter(start) } else { text.clamp(start) };
        self.go(page, place);
    }

    pub(super) fn change(&mut self, page: &mut dyn Page, mut range: Range<usize>, is_linewise: bool) {
        self.copy(page, range.clone(), is_linewise);
        if is_linewise {
            // The line itself stays, with the space in front.
            let text = Text(page.text());
            let line = text.line(range.start);
            let start = text.skip_spaces(line.start, line.end);
            let last = text.line(range.end.saturating_sub(1).max(range.start));
            range = start..last.end.max(start);
        }
        self.replace(page, range.clone(), "");
        self.has_changed = true;
        self.write_at(page, range.start);
    }

    pub(super) fn paste(&mut self, page: &mut dyn Page, is_after: bool, count: usize) {
        if self.clipboard.is_empty() {
            return;
        }
        let new = self.clipboard.repeat(count);
        let text = Text(page.text());
        let line = text.line(self.cursor);
        if self.copied_lines.as_ref() != Some(&self.clipboard) {
            let start = if is_after && self.cursor < line.end { text.after(self.cursor) } else { self.cursor };
            self.replace(page, start..start, &new);
            let text = Text(page.text());
            let place = text.clamp(text.before((start + new.len()).min(text.len())));
            return self.go(page, place);
        }
        let start = if is_after && line.next == line.end {
            // There is no line break behind the last line, so the copied one goes in front.
            self.replace(page, line.end..line.end, &format!("\n{}", new.trim_end_matches('\n')));
            line.end + 1
        } else {
            let start = if is_after { line.next } else { line.start };
            self.replace(page, start..start, &new);
            start
        };
        let place = Text(page.text()).first_letter(start);
        self.go(page, place);
    }

    /// Makes one line out of so many.
    pub(super) fn join(&mut self, page: &mut dyn Page, count: usize) {
        for _ in 1..count.max(2) {
            let text = Text(page.text());
            let line = text.line(self.cursor);
            if line.next == line.end {
                return;
            }
            let end = text.line(line.next).end;
            let next = text.skip_spaces(line.next, end);
            let has_space = line.is_empty() || next == end || text.is_space(text.before(line.end));
            self.replace(page, line.end..next, if has_space { "" } else { " " });
            let place = Text(page.text()).clamp(line.end);
            self.go(page, place);
            if !page.is_writable() {
                return;
            }
        }
    }

    /// Returns how long the text is now. Some letters have a longer capital.
    pub(super) fn toggle_case(&mut self, page: &mut dyn Page, range: Range<usize>) -> usize {
        let toggle = |letter: char| -> String {
            if letter.is_uppercase() { letter.to_lowercase().collect() } else { letter.to_uppercase().collect() }
        };
        let new: String = page.text()[range.clone()].chars().map(toggle).collect();
        let length = if page.is_writable() { new.len() } else { range.len() };
        self.replace(page, range, &new);
        length
    }

    pub(super) fn indent(&mut self, page: &mut dyn Page, range: Range<usize>, is_deeper: bool) {
        let text = Text(page.text());
        let start = text.line(range.start).start;
        let end = text.line(range.end.saturating_sub(1).max(start)).end;
        let shift = |line: &str| match line.strip_prefix('\t') {
            _ if is_deeper && line.is_empty() => String::new(),
            _ if is_deeper => format!("{INDENT}{line}"),
            Some(rest) => rest.to_owned(),
            None => line.strip_prefix(INDENT).or_else(|| line.strip_prefix(' ')).unwrap_or(line).to_owned(),
        };
        let lines: Vec<String> = text.0[start..end].split('\n').map(shift).collect();
        self.replace(page, start..end, &lines.join("\n"));
        let place = Text(page.text()).first_letter(start);
        self.go(page, place);
    }
}
