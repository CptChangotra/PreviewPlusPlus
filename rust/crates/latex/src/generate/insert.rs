//! Puts a template into a note.

use super::slots::{Filled, fill};
use crate::{
    Formula, Macros, formula_at, formulas_around, knowledge::Type, library::SLOT, read, read::ends_with_command,
};
use std::ops::Range;

/// Longer formulas get a line of their own.
const MAX_INLINE: usize = 45;

/// Replaces `range` with `text` and selects `selection` afterwards.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Insertion {
    pub range: Range<usize>,
    pub text: String,
    pub selection: Range<usize>,
}

/// What is around the cursor.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Around {
    Prose,
    Formula,
    /// Inside `\text{…}`.
    Words,
}

/// Puts `template` in place of `selection`. What is selected goes into the first slot.
pub fn insert(note: &str, selection: Range<usize>, template: &str) -> Insertion {
    let (range, around) = place(note, selection);
    put(note, range, around, template)
}

/// Puts `template` in place of what was typed to find it, such as `/fraction`.
pub fn replace(note: &str, query: Range<usize>, template: &str) -> Insertion {
    let is_open = is_open(note, query.start);
    let mut rest = note.to_owned();
    rest.replace_range(query.clone(), "");
    let at = query.start..query.start;
    let Insertion { range, text, selection } =
        if is_open { put(&rest, at, Around::Formula, template) } else { insert(&rest, at, template) };
    // The template can go somewhere close by. What is in between stays.
    let whole = range.start.min(query.start)..range.end.max(query.start);
    let text = format!("{}{text}{}", &rest[whole.start..range.start], &rest[range.end..whole.end]);
    Insertion { range: whole.start..whole.end + query.len(), text, selection }
}

/// Whether a `$` before `position` waits for its partner.
pub fn is_open(note: &str, position: usize) -> bool {
    if let Some(formula) = formula_at(note, position) {
        return !formula.is_closed;
    }
    let line = note[..position].rsplit('\n').next().unwrap_or_default();
    line.replace("\\$", "").matches('$').count() % 2 == 1
}

/// Whether the cursor is where words or names go, as in `\text{…}` or `\ce{…}`.
pub fn is_among_words(note: &str, cursor: usize) -> bool {
    formula_at(note, cursor).is_some_and(|formula| {
        !matches!(kind_of_place(note, &formula, cursor), Some(Type::Formula | Type::Lines) | None)
    })
}

fn put(note: &str, range: Range<usize>, around: Around, template: &str) -> Insertion {
    let before = &note[..range.start];
    let after = &note[range.end..];
    let selected = &note[range.clone()];
    // What stands right before the cursor gets the exponent, and needs no slot.
    let takes_base = template.starts_with(SLOT) && selected.is_empty() && around == Around::Formula;
    let template = if takes_base && ends_with_atom(before) { &template[SLOT.len_utf8()..] } else { template };
    let Filled { text, open } = fill(template, Some(selected));

    let (start, end) = match around {
        Around::Prose if needs_own_line(note, &range, &text) => ("$$\n", "\n$$"),
        Around::Prose | Around::Words => ("$", "$"),
        Around::Formula => {
            let is_letter = |c: char| c.is_ascii_alphabetic();
            let merges_before = ends_with_command(before) && text.starts_with(is_letter);
            let merges_after = ends_with_command(&text) && after.starts_with(is_letter);
            (if merges_before { " " } else { "" }, if merges_after { " " } else { "" })
        }
    };
    let cursor = range.start + start.len() + open.first().map_or(text.len(), |slot| slot.start);
    Insertion { range, text: format!("{start}{text}{end}"), selection: cursor..cursor }
}

/// Where the template goes, and what is around it.
fn place(note: &str, selection: Range<usize>) -> (Range<usize>, Around) {
    let trimmed = {
        let text = &note[selection.clone()];
        let start = selection.start + text.len() - text.trim_start().len();
        start..start + text.trim().len()
    };
    for formula in formulas_around(note, selection.start) {
        let Formula { range, content, .. } = &formula;
        let is_inside = |position: usize| content.start <= position && position <= content.end;
        if is_inside(selection.start) && is_inside(selection.end) {
            let is_words = kind_of_place(note, &formula, selection.start) == Some(Type::Words);
            return (selection.clone(), if is_words { Around::Words } else { Around::Formula });
        }
        if trimmed == *range {
            return (content.clone(), Around::Formula);
        }
        // Two formulas right next to each other would share their dollar signs.
        if selection.is_empty()
            && !formula.is_display
            && (selection.start == range.end || selection.start == range.start)
        {
            let position = if selection.start == range.end { content.end } else { content.start };
            return (position..position, Around::Formula);
        }
        let overlaps = range.start < selection.end && selection.start < range.end;
        if overlaps {
            // Half a formula cannot go into a slot.
            return (selection.end.max(range.end)..selection.end.max(range.end), Around::Prose);
        }
    }
    (selection, Around::Prose)
}

/// What the innermost place around `position` is for. `None` if there is none.
fn kind_of_place(note: &str, formula: &Formula, position: usize) -> Option<Type> {
    let position = position - formula.content.start;
    let reading = read(&note[formula.content.clone()], &Macros::default());
    let around = reading.places.iter().filter(|place| place.range.start <= position && position <= place.range.end);
    around.min_by_key(|place| place.range.len()).map(|place| place.kind)
}

fn needs_own_line(note: &str, range: &Range<usize>, text: &str) -> bool {
    let line_before = note[..range.start].rsplit('\n').next().unwrap_or_default();
    let line_after = note[range.end..].split('\n').next().unwrap_or_default();
    let is_alone = line_before.trim().is_empty() && line_after.trim().is_empty();
    is_alone && (text.contains("\\begin") || text.chars().count() > MAX_INLINE)
}

fn ends_with_atom(text: &str) -> bool {
    text.ends_with(|c: char| c.is_alphanumeric() || matches!(c, '}' | ')' | ']' | '\'')) && !text.ends_with("\\}")
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `|` marks the cursor, or both ends of a selection.
    fn after(note: &str, template: &str) -> String {
        let start = note.find('|').unwrap();
        let end = note.rfind('|').unwrap().max(start + 1) - 1;
        let end = if note.matches('|').count() == 1 { start } else { end };
        let note = note.replace('|', "");
        let Insertion { range, text, selection } = insert(&note, start..end, template);
        let mut changed = format!("{}{text}{}", &note[..range.start], &note[range.end..]);
        changed.insert(selection.start, '|');
        changed
    }

    #[test]
    fn formulas_among_words_get_dollar_signs() {
        assert_eq!(after("so | is", "\\alpha"), "so $\\alpha|$ is");
        assert_eq!(after("so |x| is", "\\sqrt{▢}"), "so $\\sqrt{x}|$ is");
        assert_eq!(after("so |$x$| is", "\\frac{▢}{▢}"), "so $\\frac{x}{|}$ is");
        assert_eq!(after("$a$|", "\\beta"), "$a\\beta|$", "never two formulas back to back");
    }

    #[test]
    fn tables_get_their_own_line() {
        assert_eq!(
            after("a\n|\nb", "\\begin{matrix} ▢ \\end{matrix}"),
            "a\n$$\n\\begin{matrix} | \\end{matrix}\n$$\nb"
        );
        assert_eq!(after("a |", "\\begin{matrix} ▢ \\end{matrix}"), "a $\\begin{matrix} | \\end{matrix}$");
    }

    #[test]
    fn formulas_grow_in_place() {
        assert_eq!(after("$a|$", "\\frac{▢}{▢}"), "$a\\frac{|}{}$");
        assert_eq!(after("$|b$", "\\alpha"), "$\\alpha| b$");
        assert_eq!(after("$\\alpha|$", "x"), "$\\alpha x|$");
        assert_eq!(after("$\\frac{|}{}$", "\\pi"), "$\\frac{\\pi|}{}$");
        assert_eq!(after("$1+|a+b|$", "\\sqrt{▢}"), "$1+\\sqrt{a+b}|$");
        assert_eq!(after("$\\text{for |}$", "\\alpha"), "$\\text{for $\\alpha|$}$");
    }

    #[test]
    fn a_choice_replaces_what_was_typed_to_find_it() {
        let after = |note: &str, from: usize, template: &str| {
            let cursor = note.find('|').unwrap();
            let note = note.replace('|', "");
            let Insertion { range, text, selection } = replace(&note, from..cursor, template);
            let mut changed = format!("{}{text}{}", &note[..range.start], &note[range.end..]);
            changed.insert(selection.start, '|');
            changed
        };
        assert_eq!(after("so /frac| is", 3, "\\frac{▢}{▢}"), "so $\\frac{|}{}$ is");
        assert_eq!(after("$a+\\al|$", 3, "\\alpha"), "$a+\\alpha|$");
        assert_eq!(after("$\\al|", 1, "\\alpha"), "$\\alpha|", "the second sign is still to come");
        assert_eq!(after("$/al|", 1, "\\alpha"), "$\\alpha|");
        assert_eq!(after("$/al|$", 1, "\\alpha"), "$\\alpha|$");
        assert_eq!(after("$a$/be|", 3, "\\beta"), "$a\\beta|$");
        assert_eq!(
            after("/pmat|", 0, "\\begin{pmatrix} ▢ \\end{pmatrix}"),
            "$$\n\\begin{pmatrix} | \\end{pmatrix}\n$$"
        );
    }

    #[test]
    fn knows_words_from_formulas() {
        assert!(is_among_words("$\\text{abc}$", 8) && is_among_words("$\\ce{H2O}$", 6));
        assert!(!is_among_words("$\\frac{abc}{}$", 8) && !is_among_words("$abc$", 2));
    }

    #[test]
    fn exponents_belong_to_what_is_before_them() {
        assert_eq!(after("$x|$", "▢^{▢}"), "$x^{|}$");
        assert_eq!(after("$\\alpha|$", "▢_{▢}"), "$\\alpha_{|}$");
        assert_eq!(after("$a + |$", "▢^{▢}"), "$a + {|}^{}$");
        assert_eq!(after("$|a+b|$", "▢^{2}"), "$\\left( a+b \\right)^{2}|$");
        assert_eq!(after("|", "▢^{▢}"), "${|}^{}$");
    }
}
