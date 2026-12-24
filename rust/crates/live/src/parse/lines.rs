//! Parts that a line begins with: headings, lists, quotes and rules.

use super::{Item, Kind, Part};
use std::ops::Range;

/// Adds what every line outside of code, tables and the like begins with.
pub fn find(text: &str, parts: &mut Vec<Part>) {
    let mut solid: Vec<Range<usize>> =
        parts.iter().filter(|part| part.is_solid()).map(|part| part.range.clone()).collect();
    solid.sort_unstable_by_key(|range| range.start);
    let mut solid = solid.into_iter().peekable();
    // The box being read, and all that lies within one.
    let mut callout: Option<Range<usize>> = None;
    let mut boxes: Vec<Range<usize>> = Vec::new();
    let mut start = 0;
    for line in text.split('\n') {
        let line_start = start;
        start += line.len() + 1;
        while solid.next_if(|range| range.end <= line_start && range.start < line_start).is_some() {}
        // A formula in the middle of a line does not make the line solid.
        if solid
            .peek()
            .is_some_and(|range| range.start <= line_start && range.end >= line_start + line.trim_end().len())
        {
            boxes.extend(callout.take());
            continue;
        }
        let line = line.trim_end_matches('\r');
        let range = line_start..line_start + line.len();
        if let Some(open) = callout.as_mut().filter(|_| line.starts_with('>')) {
            open.end = range.end;
            continue;
        }
        boxes.extend(callout.take());
        if is_callout(line) {
            callout = Some(range);
        } else if let Some(kind) = kind(line) {
            parts.push(Part::new(range, kind));
        }
    }
    boxes.extend(callout);
    // What is within a box is drawn with it.
    parts
        .retain(|part| !boxes.iter().any(|callout| callout.start <= part.range.start && part.range.end <= callout.end));
    parts.extend(boxes.into_iter().map(|range| Part::new(range, Kind::Callout)));
    // Outer parts come first.
    parts.sort_by_key(|part| (part.range.start, std::cmp::Reverse(part.range.end)));
}

fn kind(line: &str) -> Option<Kind> {
    let first = line.chars().next()?;
    match first {
        '#' => {
            let level = line.len() - line.trim_start_matches('#').len();
            (level <= 6 && line[level..].starts_with([' ', '\t'])).then_some(Kind::Heading { level })
        }
        '>' => Some(Kind::Quote),
        '-' | '*' | '_' if line.trim_end().len() >= 3 && line.trim_end().chars().all(|char| char == first) => {
            Some(Kind::Rule)
        }
        _ => item(line).map(Kind::Item),
    }
}

/// `> [!tip] Title`
fn is_callout(line: &str) -> bool {
    let Some(kind) = line.strip_prefix('>').and_then(|rest| rest.trim_start().strip_prefix("[!")) else { return false };
    let length = kind.len() - kind.trim_start_matches(|char: char| char.is_ascii_alphabetic()).len();
    length > 0 && kind[length..].starts_with(']')
}

fn item(line: &str) -> Option<Item> {
    let rest = line.trim_start_matches([' ', '\t']);
    let indent = line.len() - rest.len();
    let width: usize = line[..indent].chars().map(|char| if char == '\t' { 2 } else { 1 }).sum();
    let depth = width / 2;
    if rest.starts_with(['-', '+', '*']) && rest[1..].starts_with(' ') {
        let mut signs = rest[2..].chars();
        let task = match (signs.next(), signs.next(), signs.next()) {
            (Some('['), Some(state @ (' ' | 'x' | 'X')), Some(']')) => Some(state != ' '),
            _ => None,
        };
        let marker = if task.is_none() { 2 } else { 5 + usize::from(rest[5..].starts_with(' ')) };
        return Some(Item { depth, indent, marker, is_ordered: false, task });
    }
    let digits = rest.len() - rest.trim_start_matches(|char: char| char.is_ascii_digit()).len();
    let is_ordered = digits > 0 && rest[digits..].starts_with(". ");
    is_ordered.then_some(Item { depth, indent, marker: digits + 2, is_ordered, task: None })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lines_say_what_they_are() {
        assert_eq!(kind("### a"), Some(Kind::Heading { level: 3 }));
        assert_eq!(kind("#a"), None, "a tag");
        assert_eq!(kind("---"), Some(Kind::Rule));
        assert_eq!(kind("> a"), Some(Kind::Quote));
        assert_eq!(kind("a - b"), None);
    }

    #[test]
    fn items_know_their_depth_and_task() {
        let task = item("    - [x] a").expect("an item");
        assert_eq!((task.depth, task.indent, task.marker, task.task), (2, 4, 6, Some(true)));
        assert_eq!(item("- [ ]").map(|item| item.marker), Some(5));
        assert_eq!(item("\t12. a").map(|item| (item.depth, item.marker, item.is_ordered)), Some((1, 4, true)));
        assert_eq!((item("-a"), item("1.a"), item("2024 was")), (None, None, None));
    }
}
