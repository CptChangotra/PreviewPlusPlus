//! What an editor has to offer.

use crate::Search;
use std::ops::Range;

pub trait Page {
    fn text(&self) -> &str;

    fn selection(&self) -> Range<usize>;

    /// Selects a part of the text, or puts the cursor somewhere if that is empty. The `cursor` is
    /// at one of its ends and should be visible afterwards.
    fn select(&mut self, range: Range<usize>, cursor: usize);

    fn is_writable(&self) -> bool;

    /// Changes the text in a step of its own for undo, and leaves the cursor at `cursor`.
    fn replace(&mut self, range: Range<usize>, text: &str, cursor: usize);

    /// What Enter does while writing, which may continue a list.
    fn new_line(&mut self);

    fn undo(&mut self);

    fn redo(&mut self);

    /// Puts text on the clipboard. It comes from `range`, where a line break may be missing at the end.
    fn copy(&mut self, text: &str, range: Range<usize>);

    fn lines_on_screen(&self) -> f64;

    /// The place one row above or below on the screen, for long paragraphs.
    fn beside(&self, from: usize, is_down: bool) -> usize;

    /// Shows the find bar for `/` and `?`.
    fn find(&mut self, search: Search);

    /// Goes to the next match for `n` and `N`.
    fn find_next(&mut self, search: Search);

    /// A list may begin with signs that nobody sees. The cursor cannot rest there.
    fn after_signs(&self, place: usize) -> usize {
        place
    }

    /// Where the text ends that was typed from `start` on. Some may have been added behind the cursor.
    fn end_of_typed(&self, _start: usize, end: usize) -> usize {
        end
    }

    /// Something was to be changed in a text that is only for reading.
    fn refuse(&mut self) {}
}
