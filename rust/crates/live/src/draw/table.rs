//! Tables, in place of their source.
//!
//! Swift: InlineMarkdownTableView.swift

use super::{Sheet, lines::label, words_only};
use std::ops::Range;

impl Sheet<'_> {
    pub(super) fn table(&mut self, range: &Range<usize>, columns: &[&str], head: usize, is_touched: bool) {
        let lines = self.lines(range);
        if is_touched {
            return self.source(lines);
        }
        let source = &self.text[range.clone()];
        let mut rows = source.lines().enumerate().filter(|(line, _)| *line != 1).map(|(line, row)| {
            let tag = if line == 0 { "th" } else { "td" };
            let mut cells = cells(row).into_iter();
            let cell = |align: &&str| {
                let words = words_only(&cells.next().unwrap_or_default());
                let class = if align.is_empty() { String::new() } else { format!(" class=\"{align}\"") };
                format!("<{tag}{class}>{words}</{tag}>")
            };
            format!("<tr>{}</tr>", columns.iter().map(cell).collect::<String>())
        });
        let head_row = rows.next().unwrap_or_default();
        let body: String = rows.collect();
        let html = format!("<table{}><thead>{head_row}</thead><tbody>{body}</tbody></table>", label(source));
        self.block(lines, "table-block", head, html);
    }
}

/// The cells of a row. `\|` is a letter like any other.
fn cells(row: &str) -> Vec<String> {
    let row = row.trim();
    let row = row.strip_prefix('|').unwrap_or(row);
    let mut cells = vec![String::new()];
    let mut is_escaped = false;
    for char in row.chars() {
        let cell = cells.last_mut().expect("never empty");
        match char {
            '|' if is_escaped => {
                cell.pop();
                cell.push(char);
            }
            '|' => cells.push(String::new()),
            _ => cell.push(char),
        }
        is_escaped = char == '\\' && !is_escaped;
    }
    if cells.last().is_some_and(|last| last.trim().is_empty()) {
        cells.pop();
    }
    cells.into_iter().map(|cell| cell.trim().to_owned()).collect()
}

#[cfg(test)]
mod tests {
    use super::cells;

    #[test]
    fn rows_are_split_at_bars() {
        assert_eq!(cells("| a | b \\| c |"), ["a", "b | c"]);
        assert_eq!(cells("a | b"), ["a", "b"]);
        assert_eq!(cells("|  | x |"), ["", "x"]);
    }
}
