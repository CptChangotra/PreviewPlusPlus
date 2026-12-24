//! The keys of Normal mode.

use super::{Mode, Vim, count, first, motions::Answer};
use crate::{page::Page, text::Text};

impl Vim {
    /// Runs a command as soon as it is complete. Returns whether it was.
    pub(super) fn run(&mut self, page: &mut dyn Page, command: &str) -> bool {
        let (times, rest) = count(command);
        let Some((key, after)) = first(rest) else { return false };
        if self.mode.is_visual() {
            return self.run_visual(page, key, after, times);
        }
        if "dcy><".contains(key) {
            let (inner, after) = count(after);
            // `2d3w` takes six words.
            let times = (times.is_some() || inner.is_some()).then(|| times.unwrap_or(1) * inner.unwrap_or(1));
            return self.operate(page, key, after, times);
        }
        if key == 'r' {
            return self.replace_letters(page, after, times.unwrap_or(1));
        }
        match self.motion(page, key, after, times, self.cursor) {
            Answer::Unfinished => return false,
            Answer::To(None) => return true,
            Answer::To(Some(motion)) => {
                let place = Text(page.text()).clamp(motion.target);
                if matches!(key, 'j' | 'k') {
                    self.go_in_column(page, place)
                } else {
                    self.go(page, place)
                }
                return true;
            }
            Answer::NoMotion => {}
        }
        if self.search_key(page, key) || self.writing_key(page, key) {
            return true;
        }
        self.other_key(page, key, times);
        true
    }

    fn other_key(&mut self, page: &mut dyn Page, key: char, count: Option<usize>) {
        let times = count.unwrap_or(1);
        let letters = self.letters(page, times);
        match key {
            'v' | 'V' => {
                self.anchor = self.cursor;
                self.mode = if key == 'v' { Mode::Visual } else { Mode::VisualLine };
                self.show_selection(page);
            }
            'x' => self.delete(page, letters, false),
            'X' => {
                let text = Text(page.text());
                let line = text.line(self.cursor).start;
                let start =
                    (0..times).fold(self.cursor, |place, _| if place > line { text.before(place) } else { place });
                self.delete(page, start..self.cursor, false);
            }
            's' => {
                self.copy(page, letters.clone(), false);
                self.replace(page, letters.clone(), "");
                self.write_at(page, letters.start);
            }
            'S' => drop(self.operate(page, 'c', "c", count)),
            'D' => drop(self.operate(page, 'd', "$", count)),
            'C' => drop(self.operate(page, 'c', "$", count)),
            'Y' => drop(self.operate(page, 'y', "y", count)),
            'p' | 'P' => self.paste(page, key == 'p', times),
            'J' => self.join(page, count.unwrap_or(2)),
            '~' if !letters.is_empty() => {
                let length = self.toggle_case(page, letters.clone());
                let place = Text(page.text()).clamp(letters.start + length);
                self.go(page, place);
            }
            'u' => {
                (0..times).for_each(|_| page.undo());
                self.settle(page);
            }
            '.' => self.repeat_change(page),
            _ => {}
        }
    }

    /// `r` with the letter that comes in place of the others.
    fn replace_letters(&mut self, page: &mut dyn Page, after: &str, times: usize) -> bool {
        let Some((new, _)) = first(after) else { return false };
        let letters = self.letters(page, times);
        if !letters.is_empty() {
            let new = if new == '\r' { '\n' } else { new };
            self.replace(page, letters.clone(), &new.to_string().repeat(times));
            let place = Text(page.text()).clamp(letters.start + new.len_utf8() * (times - 1));
            self.go(page, place);
        }
        true
    }
}
