//! Places in a text.
//!
//! * `words` are what `w`, `b` and `e` go through.
//! * `places` are paragraphs, brackets and single letters.
//! * `objects` are what stands behind `i` and `a`, such as `iw`.

mod objects;
mod places;
mod words;

use unicode_segmentation::UnicodeSegmentation;

/// Where a motion leads.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Motion {
    pub target: usize,
    /// An operator takes the letter at the target as well.
    pub is_inclusive: bool,
    /// An operator takes whole lines.
    pub is_linewise: bool,
}

impl Motion {
    pub fn to(target: usize) -> Self {
        Self { target, ..Self::default() }
    }

    pub fn including(target: usize) -> Self {
        Self { is_inclusive: true, ..Self::to(target) }
    }

    pub fn lines_to(target: usize) -> Self {
        Self { is_linewise: true, ..Self::to(target) }
    }
}

/// `end` is in front of the line break. Without one, `next` is the end as well.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Line {
    pub start: usize,
    pub end: usize,
    pub next: usize,
}

impl Line {
    pub const fn is_empty(self) -> bool {
        self.start == self.end
    }

    const fn is_last(self) -> bool {
        self.next == self.end
    }
}

#[derive(Clone, Copy)]
pub struct Text<'a>(pub &'a str);

impl Text<'_> {
    pub const fn len(self) -> usize {
        self.0.len()
    }

    // Letters.

    pub fn after(self, place: usize) -> usize {
        self.0[place..].graphemes(true).next().map_or(self.len(), |letter| place + letter.len())
    }

    pub fn before(self, place: usize) -> usize {
        self.0[..place].graphemes(true).next_back().map_or(0, |letter| place - letter.len())
    }

    /// The closest place that lies between two letters.
    pub fn floor(self, place: usize) -> usize {
        let place = self.0.floor_char_boundary(place);
        let start = self.0[..place].rfind('\n').map_or(0, |index| index + 1);
        let letters = self.0[start..].grapheme_indices(true).map(|(index, _)| start + index);
        letters.take_while(|index| *index <= place).last().unwrap_or(place)
    }

    pub fn is_space(self, place: usize) -> bool {
        self.0[place..].chars().next().is_some_and(char::is_whitespace)
    }

    // Lines.

    /// The line around a place, which may also be inside of a letter or behind the end.
    pub fn line(self, place: usize) -> Line {
        let place = self.0.floor_char_boundary(place);
        let start = self.0[..place].rfind('\n').map_or(0, |index| index + 1);
        let end = self.0[place..].find('\n').map_or(self.len(), |index| place + index);
        Line { start, end, next: (end + 1).min(self.len()) }
    }

    /// The last place on a line where the cursor can rest.
    pub fn last_column(self, place: usize) -> usize {
        let line = self.line(place);
        if line.is_empty() { line.start } else { self.before(line.end) }
    }

    pub fn clamp(self, place: usize) -> usize {
        place.min(self.last_column(place))
    }

    pub fn first_letter(self, place: usize) -> usize {
        let line = self.line(place);
        let start = self.skip_spaces(line.start, line.end);
        if start == line.end { self.last_column(place) } else { start }
    }

    /// The first place that is no space, but not behind `end`.
    pub fn skip_spaces(self, mut place: usize, end: usize) -> usize {
        while place < end && self.is_space(place) {
            place = self.after(place);
        }
        place
    }

    /// The start of the line that is so many lines below, or above. Goes as far as it can, and is
    /// nothing if that is nowhere.
    pub fn line_beside(self, place: usize, by: isize) -> Option<usize> {
        let first = self.line(place).start;
        let mut start = first;
        for _ in 0..by.unsigned_abs() {
            if by > 0 {
                let line = self.line(start);
                if line.is_last() {
                    break;
                }
                start = line.next;
            } else if start > 0 {
                start = self.line(start - 1).start;
            } else {
                break;
            }
        }
        (start != first || by == 0).then_some(start)
    }

    pub fn column(self, place: usize) -> usize {
        self.0[self.line(place).start..place].graphemes(true).count()
    }

    pub fn at_column(self, column: usize, line_start: usize) -> usize {
        let last = self.last_column(line_start);
        let mut letters = self.0[line_start..last].grapheme_indices(true);
        letters.nth(column).map_or(last, |(index, _)| line_start + index)
    }

    /// Where a line starts. Lines count from one.
    pub fn start_of_line(self, number: usize) -> usize {
        let by = isize::try_from(number.saturating_sub(1)).unwrap_or(isize::MAX);
        self.line_beside(0, by).unwrap_or(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn columns_count_letters() {
        let text = Text("ä👩‍💻b\nxyz\n");
        let line = text.line(0).next;
        assert_eq!(text.column(text.last_column(0)), 2);
        assert_eq!((text.at_column(2, 0), text.at_column(9, line)), (text.last_column(0), line + 2));
        assert_eq!((text.floor(5), text.after(2)), (2, text.last_column(0)));
    }

    #[test]
    fn lines_end_where_the_text_does() {
        let text = Text("a\nb\n");
        assert_eq!(text.line(9), Line { start: 4, end: 4, next: 4 });
        assert_eq!([1, 2, 3, 99].map(|number| text.start_of_line(number)), [0, 2, 4, 4]);
        assert_eq!((text.line_beside(0, -1), text.line_beside(0, 0), text.line_beside(0, 5)), (None, Some(0), Some(4)));
    }
}
