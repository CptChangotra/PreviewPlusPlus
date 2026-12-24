//! Where a motion leads.

use super::{Vim, first};
use crate::{
    page::Page,
    text::{Motion, Text},
};

pub(super) enum Answer {
    NoMotion,
    /// It needs one more key.
    Unfinished,
    /// Motions may also lead nowhere.
    To(Option<Motion>),
}

impl Vim {
    /// `key` with what was typed `after` it, `count` times.
    pub(super) fn motion(
        &mut self,
        page: &dyn Page,
        key: char,
        after: &str,
        count: Option<usize>,
        from: usize,
    ) -> Answer {
        let text = Text(page.text());
        let times = count.unwrap_or(1);
        let repeat = |step: &dyn Fn(usize) -> usize| (0..times).fold(from, |place, _| step(place));
        Answer::To(Some(match key {
            'h' | '\u{8}' => {
                let start = text.line(from).start;
                Motion::to(repeat(&|place| if place > start { text.before(place) } else { place }))
            }
            'l' | ' ' => {
                let end = text.line(from).end;
                Motion::to(repeat(&|place| if place < end { text.after(place) } else { place }))
            }
            'j' | 'k' | '\r' | '+' | '-' => {
                let by = times as isize * if matches!(key, 'k' | '-') { -1 } else { 1 };
                let Some(line) = text.line_beside(from, by) else { return Answer::To(None) };
                if matches!(key, 'j' | 'k') {
                    let column = *self.wanted_column.get_or_insert_with(|| text.column(from));
                    Motion::lines_to(text.at_column(column, line))
                } else {
                    Motion::lines_to(text.first_letter(line))
                }
            }
            'w' | 'W' => Motion::to(repeat(&|place| text.next_word(place, key == 'W'))),
            'b' | 'B' => Motion::to(repeat(&|place| text.previous_word(place, key == 'B'))),
            'e' | 'E' => Motion::including(repeat(&|place| text.word_end(place, key == 'E'))),
            '0' => Motion::to(text.line(from).start),
            '^' => Motion::to(text.first_letter(from)),
            '_' => Motion::lines_to(text.first_letter(from)),
            '$' => {
                let line = text.line_beside(from, times as isize - 1).unwrap_or(from);
                Motion { is_inclusive: !text.line(line).is_empty(), ..Motion::to(text.last_column(line)) }
            }
            'G' => {
                let line = count.map_or(text.line(text.len()).start, |number| text.start_of_line(number));
                Motion::lines_to(text.first_letter(line))
            }
            '{' | '}' => Motion::to(repeat(&|place| text.paragraph(place, key == '}'))),
            '%' => return Answer::To(text.matching_bracket(from).map(Motion::including)),
            'f' | 'F' | 't' | 'T' => {
                let Some((wanted, _)) = first(after) else { return Answer::Unfinished };
                self.last_find = Some((key, wanted));
                return Answer::To(find(text, (key, wanted), from, times));
            }
            ';' | ',' => return Answer::To(self.find_again(text, key == ',', from, times)),
            'g' => return Self::g_motion(page, after, from, times),
            _ => return Answer::NoMotion,
        }))
    }

    fn g_motion(page: &dyn Page, after: &str, from: usize, times: usize) -> Answer {
        let text = Text(page.text());
        let repeat = |step: &dyn Fn(usize) -> usize| (0..times).fold(from, |place, _| step(place));
        let Some((second, _)) = first(after) else { return Answer::Unfinished };
        Answer::To(Some(match second {
            'g' => Motion::lines_to(text.first_letter(text.start_of_line(times))),
            'e' | 'E' => Motion::including(repeat(&|place| text.previous_word_end(place, second == 'E'))),
            // One row on the screen, for long paragraphs.
            'j' | 'k' => Motion::to(repeat(&|place| page.beside(place, second == 'j'))),
            '_' => Motion::including(text.last_column(from)),
            _ => return Answer::To(None),
        }))
    }

    /// `;` and `,`, which goes the other way.
    fn find_again(&self, text: Text, is_reversed: bool, from: usize, times: usize) -> Option<Motion> {
        let (key, wanted) = self.last_find?;
        let flipped = if key.is_lowercase() { key.to_ascii_uppercase() } else { key.to_ascii_lowercase() };
        let key = if is_reversed { flipped } else { key };
        // `t` stopped in front of the letter and would find it again.
        let from = match key {
            't' => text.after(from),
            'T' => text.before(from),
            _ => from,
        };
        find(text, (key, wanted), from, times)
    }
}

fn find(text: Text, (key, wanted): (char, char), from: usize, times: usize) -> Option<Motion> {
    let is_forward = matches!(key, 'f' | 't');
    let target = text.find(wanted, from, is_forward, matches!(key, 't' | 'T'), times)?;
    Some(Motion { is_inclusive: is_forward, ..Motion::to(target) })
}
