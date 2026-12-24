//! Vim's keys. Here is only what they mean: where a motion leads and what a command does.
//!
//! * `text` knows words, lines, brackets and other places in a text.
//! * `keys` has the modes and the commands.
//! * `page` is what an editor has to offer, so that the commands can work on it.
//!
//! Every place in the text is counted in bytes and lies between two letters as a reader sees them.
//!
//! Swift: VimKeys.swift, VimMotions.swift

mod keys;
mod page;
mod text;

pub use keys::{Key, Mode, Vim};
pub use page::Page;

use std::ops::Range;

/// The end of the letter that begins at `place`, or `place` itself at the end of a line.
pub fn after_letter(text: &str, place: usize) -> usize {
    let text = text::Text(text);
    let place = place.min(text.len());
    if place < text.line(place).end { text.after(place) } else { place }
}

/// What was asked for with `/`, `?`, `n` or `N`. It begins at the cursor.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Search {
    pub from: usize,
    pub is_forward: bool,
}

impl Search {
    /// The first match after the cursor, or going up the last one before it. Behind the end of the
    /// text it goes on at its other end.
    pub fn first_of(self, matches: &[Range<usize>]) -> Option<usize> {
        let last = matches.len().checked_sub(1)?;
        Some(if self.is_forward {
            matches.iter().position(|found| found.start > self.from).unwrap_or(0)
        } else {
            matches.iter().rposition(|found| found.start < self.from).unwrap_or(last)
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matches_count_from_the_cursor_and_go_around() {
        let matches = [2..3, 6..7, 9..10];
        let first = |from, is_forward| Search { from, is_forward }.first_of(&matches);
        assert_eq!(first(2, true), Some(1), "the one under the cursor is skipped");
        assert_eq!((first(0, true), first(9, true)), (Some(0), Some(0)));
        assert_eq!((first(6, false), first(2, false)), (Some(0), Some(2)));
        assert_eq!(Search { from: 0, is_forward: true }.first_of(&[]), None);
    }
}
