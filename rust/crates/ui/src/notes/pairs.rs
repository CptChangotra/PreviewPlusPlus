//! Signs that come in twos, such as brackets and stars.
//!
//! Swift: MarkdownPairs.swift, autoPairClosing in MarkdownAutocompleteEngine.swift

use super::editing::Change;
use std::ops::Range;

/// Emphasis and links do not go on for longer than this.
const MAX_LOOK: usize = 5000;

/// What happens when `typed` is written at `cursor` and means more than itself. `with_stars` is false
/// where a star is only a star, as in code and formulas.
pub fn typed(text: &str, cursor: usize, typed: &str, with_stars: bool) -> Option<Change> {
    if is_closing(text, cursor, typed) {
        // The second one is there already.
        let end = cursor + typed.len();
        return Some(Change { range: cursor..cursor, text: String::new(), selection: end..end });
    }
    if typed == " " && with_stars {
        return unused_stars(text, cursor).map(|unused| Change::insert(unused, " "));
    }
    let closing = match typed {
        "[" => "]",
        "(" => ")",
        "*" if with_stars && !is_escaped(text, cursor) => "*",
        "$" if !is_escaped(text, cursor) => "$",
        _ => return None,
    };
    let inside = cursor + typed.len();
    Some(Change { range: cursor..cursor, text: format!("{typed}{closing}"), selection: inside..inside })
}

/// Whether `typed` stands behind the cursor already and closes something in front of it.
fn is_closing(text: &str, cursor: usize, typed: &str) -> bool {
    if !text[cursor..].starts_with(typed) {
        return false;
    }
    let before = paragraph(text, cursor);
    match typed {
        "*" => stars_close(before),
        ")" => is_open(before, '(', ')'),
        "]" => is_open(before, '[', ']'),
        _ => false,
    }
}

fn is_open(text: &str, open: char, close: char) -> bool {
    let count = |depth: usize, char| match char {
        _ if char == open => depth + 1,
        _ if char == close => depth.saturating_sub(1),
        _ => depth,
    };
    text.chars().fold(0, count) > 0
}

/// Whether the text ends inside of emphasis that a star would close. Straight after the first stars, as in
/// `*|*`, another one starts `**|**` instead.
fn stars_close(text: &str) -> bool {
    let chars: Vec<char> = text.chars().collect();
    let (mut open, mut index) = (0, 0);
    while index < chars.len() {
        if chars[index] != '*' {
            index += if chars[index] == '\\' { 2 } else { 1 };
            continue;
        }
        let start = index;
        index += chars[start..].iter().take_while(|&&char| char == '*').count();
        let follows_text = start > 0 && !chars[start - 1].is_whitespace();
        if follows_text && open > 0 {
            open -= (index - start).min(open);
        } else if index == chars.len() {
            return false;
        } else if !chars[index].is_whitespace() {
            open += index - start;
        }
    }
    // A star behind a backslash is only a star.
    open > 0 && index == chars.len() && !text.ends_with(char::is_whitespace)
}

/// `* item` and `2 * 3`: with a space behind it, a star was not meant for emphasis. The stars that
/// were added behind the cursor go away again.
fn unused_stars(text: &str, cursor: usize) -> Option<Range<usize>> {
    let (before, after) = (&text[..cursor], &text[cursor..]);
    let count = after.len() - after.trim_start_matches('*').len();
    let rest = before.trim_end_matches('*');
    let is_apart = rest.is_empty() || rest.ends_with(char::is_whitespace);
    let is_unused = count > 0
        && before.len() - rest.len() == count
        && is_apart
        && after[count..].chars().next().is_none_or(char::is_whitespace);
    is_unused.then(|| cursor..cursor + count)
}

fn is_escaped(text: &str, cursor: usize) -> bool {
    let before = &text[..cursor];
    (before.len() - before.trim_end_matches('\\').len()) % 2 == 1
}

/// From the last empty line on, because emphasis and links end there.
fn paragraph(text: &str, cursor: usize) -> &str {
    let from = text.ceil_char_boundary(cursor.saturating_sub(MAX_LOOK));
    let near = &text[from..cursor];
    near.rfind("\n\n").map_or(near, |gap| &near[gap + 2..])
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The cursor is at the `|`.
    fn after(text: &str, typed_text: &str) -> String {
        let cursor = text.find('|').expect("a cursor");
        let text = text.replacen('|', "", 1);
        let change =
            typed(&text, cursor, typed_text, true).unwrap_or_else(|| Change::insert(cursor..cursor, typed_text));
        let mut text = change.apply(&text);
        text.insert(change.selection.start, '|');
        text
    }

    #[test]
    fn openings_bring_their_closing() {
        assert_eq!(after("a |", "("), "a (|)");
        assert_eq!(after("[|]", "["), "[[|]]");
        assert_eq!(after("|", "$"), "$|$");
        assert_eq!(after("*|*", "*"), "**|**");
        assert_eq!(after("\\|", "*"), "\\*|");
    }

    #[test]
    fn closings_are_stepped_over() {
        assert_eq!(after("(a|)", ")"), "(a)|");
        assert_eq!(after("a|)", ")"), "a)|)", "nothing is open");
        assert_eq!(after("**a|**", "*"), "**a*|*");
        assert_eq!(after("**a*|*", "*"), "**a**|");
        assert_eq!(after("[[ä|]]", "]"), "[[ä]|]");
    }

    #[test]
    fn a_star_with_a_space_is_only_a_star() {
        assert_eq!(after("*|*", " "), "* |");
        assert_eq!(after("2 *|* 3", " "), "2 * | 3");
        assert_eq!(after("*a|*", " "), "*a |*");
    }

    #[test]
    fn stars_stay_alone_in_code() {
        assert_eq!(typed("a", 1, "*", false), None);
    }
}
