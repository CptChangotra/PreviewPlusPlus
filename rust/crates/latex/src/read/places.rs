//! The places in a formula that hold a part of something.

use super::{Formula, Macros, formula_at, read};
use crate::knowledge::Type;
use std::ops::Range;

/// For `\frac{a}{}` there are two: `a`, and the empty one after it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Place {
    pub range: Range<usize>,
    pub kind: Type,
    /// In a table, where an empty place is nothing unusual.
    pub is_cell: bool,
    pub is_blank: bool,
}

/// Where Tab leads: into the next place, then behind the command, then behind the formula.
pub fn next_place(note: &str, cursor: usize) -> Option<Range<usize>> {
    let (formula, places, commands) = around(note, cursor)?;
    let behind = commands.iter().filter(|range| range.contains(&cursor)).map(|range| range.end).max();
    let behind = behind.filter(|&end| end < formula.content.end);
    let place = places.into_iter().find(|place| place.start > cursor);
    match (place, behind) {
        // Places of another command come after leaving this one.
        (Some(place), Some(end)) if place.start > end => Some(end..end),
        (Some(place), _) => Some(place),
        (None, Some(end)) => Some(end..end),
        (None, None) => Some(formula.range.end..formula.range.end),
    }
}

/// The way back.
pub fn previous_place(note: &str, cursor: usize) -> Option<Range<usize>> {
    let (formula, places, _) = around(note, cursor)?;
    let place = places.into_iter().rev().find(|place| place.end < cursor);
    Some(place.unwrap_or(formula.range.start..formula.range.start))
}

/// Whether typing `sign` should only move behind the one that is there already.
pub fn is_at_closing(note: &str, cursor: usize, sign: char) -> bool {
    if sign == '$' {
        return is_at_closing_dollar(note, cursor);
    }
    let Some(formula) = formula_at(note, cursor).filter(|formula| formula.is_closed) else { return false };
    let source = &note[formula.content.clone()];
    note[cursor..].starts_with(sign)
        && match sign {
            // One more is needed if a brace is still open.
            '}' => source.matches('{').count() <= source.matches('}').count(),
            _ => false,
        }
}

/// Between the two of an empty `$|$`, a second one starts `$$|$$` instead.
fn is_at_closing_dollar(note: &str, cursor: usize) -> bool {
    let closes = |at: usize| formula_at(note, at).filter(|formula| formula.is_closed && formula.content.end == at);
    note[cursor..].starts_with('$')
        && match closes(cursor) {
            Some(formula) => formula.is_display || !formula.content.is_empty(),
            // Between the two that end `$$x$$`.
            None => note[..cursor].ends_with('$') && closes(cursor - 1).is_some_and(|formula| formula.is_display),
        }
}

type Around = (Formula, Vec<Range<usize>>, Vec<Range<usize>>);

/// The formula at the cursor, with its places and outermost commands as positions in the note.
fn around(note: &str, cursor: usize) -> Option<Around> {
    let formula = formula_at(note, cursor)?;
    let reading = read(&note[formula.content.clone()], &Macros::default());
    let offset = formula.content.start;
    let shift = |range: &Range<usize>| range.start + offset..range.end + offset;
    // A place that contains others is not a stop of its own.
    let is_innermost = |place: &&Place| {
        let holds = |other: &Place| {
            other.range != place.range && place.range.start <= other.range.start && other.range.end <= place.range.end
        };
        !reading.places.iter().any(holds)
    };
    let mut places: Vec<_> = reading.places.iter().filter(is_innermost).map(|place| shift(&place.range)).collect();
    for place in &mut places {
        // In an empty cell, one space stays on both sides.
        if note[place.clone()].trim().is_empty() {
            let middle = place.start + place.len().div_ceil(2);
            *place = middle..middle;
        }
    }
    places.dedup();
    Some((formula, places, reading.commands.iter().map(shift).collect()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn walk(note: &str, from: usize) -> Vec<Range<usize>> {
        let mut cursor = from;
        std::iter::from_fn(|| {
            let next = next_place(note, cursor)?;
            cursor = next.end;
            Some(next)
        })
        .take(6)
        .collect()
    }

    #[test]
    fn tab_goes_through_the_parts_and_out() {
        // Top, bottom, behind the fraction, behind the formula.
        assert_eq!(walk(r"$\frac{}{} + 1$", 7), [9..9, 10..10, 15..15]);
        assert_eq!(walk(r"$\frac{ab}{c}$", 1), [7..9, 11..12, 14..14]);
    }

    #[test]
    fn inner_places_come_before_what_follows() {
        assert_eq!(walk(r"$\sqrt{\frac{}{}}$", 1), [13..13, 15..15, 18..18]);
    }

    #[test]
    fn shift_tab_goes_back() {
        assert_eq!(previous_place(r"$\frac{a}{}$", 10), Some(7..8));
        assert_eq!(previous_place(r"$\frac{a}{}$", 7), Some(0..0));
        assert_eq!(previous_place("words", 2), None);
    }

    #[test]
    fn closing_signs_are_typed_over() {
        assert!(is_at_closing(r"$\frac{a}{}$", 8, '}') && is_at_closing("$a$", 2, '$'));
        assert!(!is_at_closing(r"$\frac{\sqrt{a}$", 14, '}'), "this one is missing");
        assert!(!is_at_closing("a $5", 2, '$'));
        assert!(is_at_closing("$$a$$", 3, '$') && is_at_closing("$$a$$", 4, '$') && is_at_closing("$$$$", 2, '$'));
        assert!(!is_at_closing("$$", 1, '$') && !is_at_closing("$$a$$", 0, '$') && !is_at_closing("$$a$$", 5, '$'));
    }

    #[test]
    fn empty_cells_are_places() {
        let note = r"$\begin{pmatrix}  &  \\  &  \end{pmatrix}$";
        assert_eq!(walk(note, 17), [20..20, 24..24, 27..27, 42..42]);
    }
}
