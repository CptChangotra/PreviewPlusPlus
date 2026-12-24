//! `d`, `c`, `y`, `>` and `<`, which wait for what they should be done to.

use super::{Vim, first, motions::Answer};
use crate::{
    page::Page,
    text::{Motion, Text},
};
use std::ops::Range;

/// What a command takes, and whether these are whole lines.
type Taken = (Range<usize>, bool);

impl Vim {
    /// `after` is what follows the operator. Returns whether the command is complete.
    pub(super) fn operate(&mut self, page: &mut dyn Page, operator: char, after: &str, count: Option<usize>) -> bool {
        let Some((key, rest)) = first(after) else { return false };
        let text = Text(page.text());
        let taken = match key {
            _ if key == operator => {
                let start = text.line(self.cursor).start;
                let last = text.line_beside(self.cursor, count.unwrap_or(1) as isize - 1).unwrap_or(start);
                Some((start..text.line(last).next, true))
            }
            'i' | 'a' => match first(rest) {
                Some((object, _)) => text.object(object, self.cursor, key == 'a'),
                None => return false,
            },
            _ => match self.moved_over(page, operator, key, rest, count) {
                Some(taken) => taken,
                None => return false,
            },
        };
        if let Some((range, is_linewise)) = taken {
            self.do_to(page, operator, range, is_linewise);
        }
        true
    }

    /// What lies between the cursor and where a motion leads. The outer `None` waits for more keys.
    fn moved_over(
        &mut self,
        page: &dyn Page,
        operator: char,
        key: char,
        after: &str,
        count: Option<usize>,
    ) -> Option<Option<Taken>> {
        let text = Text(page.text());
        let is_on_word = self.cursor < text.len() && !text.is_space(self.cursor);
        // `cw` leaves the space behind the word.
        let key = match key {
            'w' if operator == 'c' && is_on_word => 'e',
            'W' if operator == 'c' && is_on_word => 'E',
            _ => key,
        };
        if operator == 'c' && matches!(key, 'e' | 'E') && self.is_at_word_end(text, key == 'E') {
            // `e` would go on to the next word, but this one is the first.
            let last = (1..count.unwrap_or(1)).fold(self.cursor, |place, _| text.word_end(place, key == 'E'));
            return Some(Some(self.up_to(text, Motion::including(last))));
        }
        let mut motion = match self.motion(page, key, after, count, self.cursor) {
            Answer::Unfinished => return None,
            Answer::NoMotion | Answer::To(None) => return Some(None),
            Answer::To(Some(motion)) => motion,
        };
        if matches!(key, 'w' | 'W') && motion.target > self.cursor {
            motion.target = self.last_word_end(text, motion.target, key == 'W', count.unwrap_or(1));
        }
        Some(Some(self.up_to(text, motion)))
    }

    fn up_to(&self, text: Text, motion: Motion) -> Taken {
        let (low, high) = (self.cursor.min(motion.target), self.cursor.max(motion.target));
        if motion.is_linewise {
            (text.line(low).start..text.line(high).next, true)
        } else {
            (low..if motion.is_inclusive { text.after(high) } else { high }, false)
        }
    }

    /// The last word of a line ends there for `dw`, and not at the first word of the next one.
    fn last_word_end(&self, text: Text, target: usize, is_big: bool, count: usize) -> usize {
        let last = (1..count).fold(self.cursor, |place, _| text.next_word(place, is_big));
        let end = text.line(last).end;
        if target > end { end.max(self.cursor) } else { target }
    }

    fn is_at_word_end(&self, text: Text, is_big: bool) -> bool {
        let next = text.after(self.cursor);
        next >= text.len() || text.is_space(next) || text.next_word(self.cursor, is_big) == next
    }

    fn do_to(&mut self, page: &mut dyn Page, operator: char, range: Range<usize>, is_linewise: bool) {
        match operator {
            'd' => self.delete(page, range, is_linewise),
            'c' => self.change(page, range, is_linewise),
            'y' => {
                self.copy(page, range.clone(), is_linewise);
                let text = Text(page.text());
                if !is_linewise {
                    self.go(page, range.start);
                } else if range.start < text.line(self.cursor).start {
                    let place = text.at_column(text.column(self.cursor), range.start);
                    self.go(page, place);
                }
            }
            '>' => self.indent(page, range, true),
            '<' => self.indent(page, range, false),
            _ => {}
        }
    }
}
