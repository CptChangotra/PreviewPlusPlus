//! Finds the formulas in a Markdown note.
//!
//! The rules are those of the preview: `$…$` without spaces inside the signs, `$$…$$`, and both
//! only within a paragraph. What looks like a formula but breaks a rule is reported.

use super::{
    Formula, Problem,
    markdown::{code_end, fence, first_line, front_matter, is_inside_list, is_math_fence, marker, without_quote},
};
use std::ops::Range;

pub struct Finder<'a> {
    note: &'a str,
    cursor: Option<usize>,
    pub formulas: Vec<Formula>,
    pub problems: Vec<Problem>,
}

/// What ends a paragraph.
#[derive(Clone, Copy, PartialEq)]
enum Break {
    EmptyLine,
    /// A line that starts with this begins something new.
    Marker(char),
    End,
}

impl<'a> Finder<'a> {
    /// `cursor` is where someone is writing, if that matters.
    pub fn run(note: &'a str, cursor: Option<usize>) -> Self {
        let mut finder = Self { note, cursor, formulas: Vec::new(), problems: Vec::new() };
        let mut at = front_matter(note);
        while at < note.len() {
            at = finder.block(at);
        }
        finder
    }

    /// Reads the paragraph or code block at `start` and returns where it ends.
    fn block(&mut self, start: usize) -> usize {
        let line = first_line(&self.note[start..]);
        let content = without_quote(line);
        if let Some(fence) = fence(content) {
            return self.code(start + line.len(), fence, is_math_fence(content));
        }
        if content.trim().is_empty() || line.starts_with("    ") && !is_inside_list(&self.note[..start]) {
            return start + line.len();
        }
        let (end, why) = self.paragraph_end(start + line.len(), content.trim_start().starts_with('#'));
        self.paragraph(start..end, why);
        end
    }

    fn paragraph_end(&self, mut at: usize, is_heading: bool) -> (usize, Break) {
        while at < self.note.len() && !is_heading {
            let line = first_line(&self.note[at..]);
            let content = without_quote(line);
            if content.trim().is_empty() {
                return (at, Break::EmptyLine);
            }
            if let Some(marker) = marker(content) {
                return (at, Break::Marker(marker));
            }
            at += line.len();
        }
        (at, Break::End)
    }

    /// A code block. The language `math` makes it a formula.
    fn code(&mut self, start: usize, fence: &str, is_math: bool) -> usize {
        let mut end = start;
        while end < self.note.len() {
            let line = first_line(&self.note[end..]);
            let content = without_quote(line).trim();
            if content.starts_with(fence) && content.trim_start_matches(&fence[..1]).is_empty() {
                if is_math {
                    self.found(start..end, start..end, true, true);
                }
                return end + line.len();
            }
            end += line.len();
        }
        end
    }

    fn paragraph(&mut self, block: Range<usize>, why: Break) {
        let mut at = block.start;
        while let Some(length) = self.note[at..block.end].find(['$', '`', '\\']) {
            let sign = at + length;
            let rest = &self.note[sign..block.end];
            at = if let Some(escaped) = rest.strip_prefix('\\') {
                sign + 1 + escaped.chars().next().map_or(0, char::len_utf8)
            } else if rest.starts_with('`') {
                let ticks = rest.len() - rest.trim_start_matches('`').len();
                let after = code_end(&rest[ticks..], ticks).unwrap_or(0);
                sign + ticks + after
            } else if rest.starts_with("$$") {
                self.display(sign, block.end, why)
            } else {
                self.inline(sign, block.end)
            };
        }
    }

    fn display(&mut self, open: usize, end: usize, why: Break) -> usize {
        if self.cursor == Some(open + 1) {
            // Two single signs, with nothing between them yet.
            self.found(open..open + 2, open + 1..open + 1, false, true);
            return open + 2;
        }
        if let Some(close) = self.closing(open + 2, end, "$$") {
            self.found(open..close + 2, open + 2..close, true, true);
            return close + 2;
        }
        self.found(open..end, open + 2..end, true, false);
        let sign = open..open + 2;
        let rest = &self.note[end..];
        self.problems.push(match why {
            Break::EmptyLine if self.closing(end, self.note.len(), "$$").is_some() => {
                let empty = end..end + first_line(rest).len();
                Problem::error(sign, "An empty line ends this formula too early. Remove the empty line.").fix(
                    "Remove the line",
                    empty,
                    "",
                )
            }
            Break::Marker(marker) if self.closing(end, self.note.len(), "$$").is_some() => {
                let start = end + rest.find(marker).unwrap_or(0);
                let message = format!(
                    "A line of this formula starts with {marker}, which begins a list or a quote and ends the formula."
                );
                Problem::error(sign, message).fix(format!("Write {{}}{marker}"), start..start, "{}")
            }
            _ => {
                let end = open + self.note[open..end].trim_end().len();
                Problem::error(sign, "This $$ starts a formula that does not end. A second $$ is missing.").fix(
                    "Add $$",
                    end..end,
                    "$$",
                )
            }
        });
        end
    }

    fn inline(&mut self, open: usize, end: usize) -> usize {
        let start = open + 1;
        let Some(close) = self.closing(start, end, "$") else {
            // Without a second sign it is most likely an amount of money.
            let line = start..start + first_line(&self.note[start..end]).trim_end().len();
            if !is_math(&self.note[line.clone()]) {
                return start;
            }
            self.found(open..line.end, line.clone(), false, false);
            self.problems.push(
                Problem::error(open..start, "This $ starts a formula that does not end. A second $ is missing.").fix(
                    "Add $",
                    line.end..line.end,
                    "$",
                ),
            );
            return line.end;
        };
        let content = &self.note[start..close];
        let trimmed = content.trim();
        let is_being_written = self.cursor == Some(close) && !content.starts_with(char::is_whitespace);
        if trimmed.len() < content.len() && !is_being_written {
            if !is_math(content) {
                return start;
            }
            self.problems.push(
                Problem::error(open..close + 1, "Spaces right inside the $ signs keep this from being a formula.").fix(
                    "Remove the spaces",
                    start..close,
                    trimmed,
                ),
            );
        }
        self.found(open..close + 1, start..close, false, true);
        close + 1
    }

    /// The next `sign`, if possible one that is not inside braces, where the preview does not see it.
    fn closing(&self, start: usize, end: usize, sign: &str) -> Option<usize> {
        let mut depth = 0_i32;
        let mut inside = None;
        let mut at = start;
        while at < end {
            let rest = &self.note[at..end];
            let char = rest.chars().next()?;
            at += match char {
                '\\' => 1 + rest[1..].chars().next().map_or(0, char::len_utf8),
                '$' if rest.starts_with(sign) => {
                    if depth == 0 {
                        return Some(at);
                    }
                    inside.get_or_insert(at);
                    sign.len()
                }
                '{' => {
                    depth += 1;
                    1
                }
                '}' => {
                    depth -= 1;
                    1
                }
                _ => char.len_utf8(),
            };
        }
        inside
    }

    fn found(&mut self, range: Range<usize>, content: Range<usize>, is_display: bool, is_closed: bool) {
        self.formulas.push(Formula { range, content, is_display, is_closed });
    }
}

/// Whether it can only be meant as a formula.
fn is_math(text: &str) -> bool {
    text.contains('^') || text.split('\\').skip(1).any(|rest| rest.starts_with(|c: char| c.is_ascii_alphabetic()))
}
