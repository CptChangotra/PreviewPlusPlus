//! Words, and the signs between them.

use super::Text;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Kind {
    Blank,
    Word,
    Sign,
}

impl Text<'_> {
    /// A big word is anything between blanks.
    pub(super) fn kind(self, place: usize, is_big: bool) -> Kind {
        match self.0[place..].chars().next() {
            Some(letter) if !letter.is_whitespace() => {
                // Pictures such as 🎉 count as words.
                let is_word = is_big || letter == '_' || letter.is_alphanumeric() || letter > '\u{FFFF}';
                if is_word { Kind::Word } else { Kind::Sign }
            }
            _ => Kind::Blank,
        }
    }

    fn is_empty_line(self, place: usize) -> bool {
        let is_break = |place: usize| self.0.as_bytes()[place] == b'\n';
        is_break(place) && (place == 0 || is_break(place - 1))
    }

    /// Whether `w`, `b` and `ge` go on from here. They stop at empty lines.
    fn is_skipped(self, place: usize) -> bool {
        self.is_space(place) && !self.is_empty_line(place)
    }

    pub fn next_word(self, from: usize, is_big: bool) -> usize {
        if from >= self.len() {
            return self.len();
        }
        let kind = self.kind(from, is_big);
        let mut place = self.after(from);
        while kind != Kind::Blank && place < self.len() && self.kind(place, is_big) == kind {
            place = self.after(place);
        }
        while place < self.len() && self.is_skipped(place) {
            place = self.after(place);
        }
        place
    }

    pub fn word_end(self, from: usize, is_big: bool) -> usize {
        let mut place = self.skip_spaces(self.after(from), self.len());
        if place >= self.len() {
            return from.max(self.before(self.len()));
        }
        let kind = self.kind(place, is_big);
        loop {
            let next = self.after(place);
            if next >= self.len() || self.kind(next, is_big) != kind {
                return place;
            }
            place = next;
        }
    }

    pub fn previous_word(self, from: usize, is_big: bool) -> usize {
        let mut place = self.before(from);
        while place > 0 && self.is_skipped(place) {
            place = self.before(place);
        }
        if place == 0 {
            return 0;
        }
        let kind = self.kind(place, is_big);
        while kind != Kind::Blank && place > 0 && self.kind(self.before(place), is_big) == kind {
            place = self.before(place);
        }
        place
    }

    pub fn previous_word_end(self, from: usize, is_big: bool) -> usize {
        if from >= self.len() {
            return self.before(self.len());
        }
        let kind = self.kind(from, is_big);
        let mut place = if kind == Kind::Blank { self.before(from) } else { from };
        while kind != Kind::Blank && place > 0 && self.kind(place, is_big) == kind {
            place = self.before(place);
        }
        while place > 0 && self.is_skipped(place) {
            place = self.before(place);
        }
        place
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words_end_at_signs_and_stop_at_empty_lines() {
        let text = Text("one_1, two\n\nüber");
        assert_eq!([0, 5, 7, 11, 12].map(|from| text.next_word(from, false)), [5, 7, 11, 12, text.len()]);
        assert_eq!((text.next_word(0, true), text.word_end(0, false), text.word_end(5, false)), (7, 4, 9));
        assert_eq!([text.len(), 12, 11, 7, 1].map(|from| text.previous_word(from, false)), [12, 11, 7, 5, 0]);
        assert_eq!((text.previous_word_end(8, false), text.previous_word_end(12, false)), (5, 11));
    }

    #[test]
    fn a_letter_may_be_several_signs() {
        let text = Text("ne\u{301}e 👩‍💻!");
        assert_eq!((text.word_end(0, false), text.next_word(0, false)), (4, 6));
        assert_eq!(text.next_word(6, false), text.len() - 1);
    }
}
