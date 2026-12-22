//! What the lines of a Markdown note are: code, quotes, lists.

/// The length of the block with properties at the top of a note.
pub fn front_matter(note: &str) -> usize {
    if first_line(note).trim_end() != "---" {
        return 0;
    }
    let mut at = first_line(note).len();
    while at < note.len() {
        let line = first_line(&note[at..]);
        at += line.len();
        if matches!(line.trim_end(), "---" | "...") {
            return at;
        }
    }
    0
}

/// With its line break.
pub fn first_line(text: &str) -> &str {
    text.split_inclusive('\n').next().unwrap_or_default()
}

/// The line without the signs of a quote around it.
pub fn without_quote(line: &str) -> &str {
    let mut rest = line.trim_start_matches(' ');
    while let Some(inner) = rest.strip_prefix('>') {
        rest = inner.trim_start_matches(' ');
    }
    if rest.len() == line.trim_start_matches(' ').len() { line } else { rest }
}

/// The signs that start or end a block of code.
pub fn fence(line: &str) -> Option<&str> {
    let line = line.trim_start();
    let line = marker(line).map_or(line, |_| line.split_once(' ').map_or(line, |(_, rest)| rest.trim_start()));
    let mark = ["```", "~~~"].into_iter().find(|mark| line.starts_with(mark))?;
    let length = line.len() - line.trim_start_matches(&mark[..1]).len();
    Some(&line[..length])
}

pub fn is_math_fence(line: &str) -> bool {
    let language = line.trim_start_matches([' ', '-', '*', '+']).trim_start_matches(['`', '~']).trim();
    matches!(language, "math" | "latex-math")
}

/// The sign that makes a line the start of a list, quote or heading.
pub fn marker(line: &str) -> Option<char> {
    let line = line.trim_start();
    let first = line.chars().next()?;
    let is_bullet = matches!(first, '-' | '+' | '*') && line[1..].starts_with(' ') && line.trim_end().len() > 1;
    let is_heading = first == '#' && line.trim_start_matches('#').starts_with(' ');
    // Only a list that starts with 1 can interrupt a paragraph.
    let is_number = line.starts_with("1. ") || line.starts_with("1) ");
    (is_bullet || is_heading || is_number || first == '>' || fence_starts(line)).then_some(first)
}

fn fence_starts(line: &str) -> bool {
    line.starts_with("```") || line.starts_with("~~~")
}

/// Whether indented text at the end of `before` belongs to a list and is no code.
pub fn is_inside_list(before: &str) -> bool {
    let mut lines = before.lines().rev().filter(|line| !line.trim().is_empty());
    let above = lines.find(|line| !line.starts_with(' ') || is_item(line.trim_start()));
    above.is_some_and(is_item)
}

fn is_item(line: &str) -> bool {
    let digits = line.trim_start_matches(|c: char| c.is_ascii_digit());
    marker(line).is_some_and(|marker| "-+*".contains(marker))
        || digits.len() < line.len() && (digits.starts_with(". ") || digits.starts_with(") "))
}

/// Where the code that starts with `ticks` backticks ends.
pub fn code_end(text: &str, ticks: usize) -> Option<usize> {
    let mut at = 0;
    while let Some(start) = text[at..].find('`') {
        let run = text[at + start..].len() - text[at + start..].trim_start_matches('`').len();
        at += start + run;
        if run == ticks {
            return Some(at);
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn knows_what_a_line_starts() {
        let lines = ["- a", "+", "# a", "#a", "1. a", "2. a", "> a", "```rust", "a - b"];
        let found = lines.map(marker);
        assert_eq!(found, [Some('-'), None, Some('#'), None, Some('1'), None, Some('>'), Some('`'), None]);
    }

    #[test]
    fn looks_into_quotes_and_lists() {
        assert_eq!(without_quote("> > a"), "a");
        assert_eq!(fence("- ````math"), Some("````"));
        assert!(is_math_fence("- ````math"));
        assert!(is_inside_list("1. a\n\n"));
        assert!(!is_inside_list("a\n\n"));
    }

    #[test]
    fn code_ends_with_as_many_signs() {
        assert_eq!(code_end("a``b`c", 1), Some(5));
        assert_eq!(code_end("a``b", 1), None);
    }
}
