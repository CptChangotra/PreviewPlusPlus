//! What special keys do to the text. All positions are bytes.

use super::offsets::{line_end, line_start, start_of_line};
use std::ops::Range;

const INDENT: &str = "    ";

/// Replaces `range` with `text` and selects `selection` afterwards.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Change {
    pub range: Range<usize>,
    pub text: String,
    pub selection: Range<usize>,
}

impl Change {
    pub fn insert(at: Range<usize>, text: &str) -> Self {
        let end = at.start + text.len();
        Self { range: at, text: text.to_owned(), selection: end..end }
    }

    #[cfg(test)]
    fn apply(&self, text: &str) -> String {
        format!("{}{}{}", &text[..self.range.start], self.text, &text[self.range.end..])
    }
}

/// Enter in a list starts the next item. Enter in an empty item ends the list.
pub fn continue_list(text: &str, cursor: usize) -> Option<Change> {
    let start = line_start(text, cursor);
    let line = &text[start..cursor];
    let indent = line.len() - line.trim_start().len();
    let (marker, next) = list_marker(&line[indent..])?;
    if line.len() == indent + marker && text[cursor..line_end(text, cursor)].trim().is_empty() {
        return Some(Change::insert(start..cursor, ""));
    }
    Some(Change::insert(cursor..cursor, &format!("\n{}{next}", &line[..indent])))
}

/// The length of the marker a line starts with, and the marker for the line after it.
fn list_marker(line: &str) -> Option<(usize, String)> {
    for checkbox in ["- [ ] ", "- [x] ", "- [X] "] {
        if line.starts_with(checkbox) {
            return Some((checkbox.len(), "- [ ] ".to_owned()));
        }
    }
    for bullet in ["- ", "* ", "+ ", "> "] {
        if line.starts_with(bullet) {
            return Some((bullet.len(), bullet.to_owned()));
        }
    }
    let digits = line.len() - line.trim_start_matches(|c: char| c.is_ascii_digit()).len();
    let end = [". ", ") "].into_iter().find(|end| digits > 0 && line[digits..].starts_with(end))?;
    let number: u64 = line[..digits].parse().ok()?;
    Some((digits + end.len(), format!("{}{end}", number + 1)))
}

/// Moves whole lines right or left. Without a selection, moving right just inserts spaces.
pub fn indent(text: &str, selection: Range<usize>, is_back: bool) -> Change {
    let is_in_list = list_marker(text[line_start(text, selection.start)..selection.start].trim_start()).is_some();
    if selection.is_empty() && !is_back && !is_in_list {
        return Change::insert(selection, INDENT);
    }
    let range = line_start(text, selection.start)..line_end(text, selection.end);
    let shift = |line: &str| {
        if is_back {
            let spaces = line.len() - line.trim_start_matches(' ').len();
            line.strip_prefix('\t').unwrap_or(&line[spaces.min(INDENT.len())..]).to_owned()
        } else {
            format!("{INDENT}{line}")
        }
    };
    let shifted: Vec<String> = text[range.clone()].split('\n').map(shift).collect();
    let shifted = shifted.join("\n");
    let selection = if selection.is_empty() {
        // The cursor stays at the same letter.
        let moved = (selection.start + shifted.len()).saturating_sub(range.len()).max(range.start);
        moved..moved
    } else {
        range.start..range.start + shifted.len()
    };
    Change { range, text: shifted, selection }
}

/// Surrounds the selection with `marker`, or takes the marker away again.
pub fn toggle_around(text: &str, selection: Range<usize>, marker: &str) -> Change {
    let length = marker.len();
    let inner = &text[selection.clone()];
    if text[..selection.start].ends_with(marker) && text[selection.end..].starts_with(marker) {
        let range = selection.start - length..selection.end + length;
        return Change { text: inner.to_owned(), selection: range.start..range.start + inner.len(), range };
    }
    let start = selection.start + length;
    Change { text: format!("{marker}{inner}{marker}"), selection: start..start + inner.len(), range: selection }
}

/// Makes a link of the selection, ready for the address to be typed.
pub fn link(text: &str, selection: Range<usize>) -> Change {
    let label = &text[selection.clone()];
    let cursor = selection.start + if label.is_empty() { 1 } else { label.len() + 3 };
    Change { text: format!("[{label}]()"), selection: cursor..cursor, range: selection }
}

/// Puts `prefix` in front of the current line, or takes it away again.
pub fn toggle_prefix(text: &str, cursor: usize, prefix: &str) -> Change {
    let range = line_start(text, cursor)..line_end(text, cursor);
    let line = &text[range.clone()];
    let changed = match line.strip_prefix(prefix) {
        Some(rest) => rest.to_owned(),
        None => format!("{prefix}{}", line.trim_start_matches(['#']).trim_start()),
    };
    let end = range.start + changed.len();
    Change { range, text: changed, selection: end..end }
}

/// Ticks or unticks the task on a line. `None` when there is none.
pub fn toggle_task(text: &str, line: usize) -> Option<Change> {
    let start = start_of_line(text, line);
    let content = &text[start..line_end(text, start)];
    let position = ["[ ]", "[x]", "[X]"].iter().filter_map(|checkbox| content.find(checkbox)).min()?;
    let mark = start + position + 1;
    let text = if text[mark..].starts_with(' ') { "x" } else { " " };
    Some(Change::insert(mark..mark + 1, text))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enter_continues_lists() {
        let after = |text: &str| continue_list(text, text.len()).map(|change| change.apply(text));
        assert_eq!(after("  - a").as_deref(), Some("  - a\n  - "));
        assert_eq!(after("9. a").as_deref(), Some("9. a\n10. "));
        assert_eq!(after("- [x] a").as_deref(), Some("- [x] a\n- [ ] "));
        assert_eq!(after("- a\n- ").as_deref(), Some("- a\n"), "an empty item ends the list");
        assert_eq!(after("plain"), None);
    }

    #[test]
    fn tab_indents_lines_and_back() {
        let text = "- a\n- b";
        let there = indent(text, 0..text.len(), false);
        assert_eq!(there.apply(text), "    - a\n    - b");
        let indented = there.apply(text);
        assert_eq!(indent(&indented, 0..indented.len(), true).apply(&indented), text);
        assert_eq!(indent("ab", 1..1, false).apply("ab"), "a    b");
        let item = indent("- a", 3..3, false);
        assert_eq!((item.apply("- a").as_str(), item.selection), ("    - a", 7..7));
        assert_eq!(indent("a", 0..0, true).selection, 0..0);
    }

    #[test]
    fn markers_can_be_added_and_removed() {
        let bold = toggle_around("a word", 2..6, "**");
        assert_eq!((bold.apply("a word").as_str(), bold.selection.clone()), ("a **word**", 4..8));
        assert_eq!(toggle_around("a **word**", 4..8, "**").apply("a **word**"), "a word");
        assert_eq!(toggle_prefix("## x", 4, "# ").apply("## x"), "# x");
        assert_eq!(toggle_prefix("# x", 3, "# ").apply("# x"), "x");
    }

    #[test]
    fn tasks_are_ticked_in_the_right_line() {
        let text = "- [ ] a\n- [x] ü";
        assert_eq!(toggle_task(text, 0).unwrap().apply(text), "- [x] a\n- [x] ü");
        assert_eq!(toggle_task(text, 1).unwrap().apply(text), "- [ ] a\n- [ ] ü");
        assert_eq!(toggle_task("none", 0), None);
    }

    #[test]
    fn links_wait_for_what_is_missing() {
        assert_eq!(link("see it", 4..6), Change { range: 4..6, text: "[it]()".into(), selection: 9..9 });
        assert_eq!(link("", 0..0).selection, 1..1);
    }
}
