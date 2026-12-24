//! What a command can take as a whole, such as `iw` for a word or `a(` for brackets with what is inside.

use super::{Text, words::Kind};
use std::ops::Range;

/// A part of the text, and whether it is made of whole lines.
type Object = (Range<usize>, bool);

impl Text<'_> {
    /// With `is_around`, it also takes the brackets or the space next to the words.
    pub fn object(self, key: char, place: usize, is_around: bool) -> Option<Object> {
        let inline = |range| (range, false);
        match key {
            'w' | 'W' => self.word_object(place, key == 'W', is_around).map(inline),
            'p' => self.paragraph_object(place, is_around),
            '"' | '\'' | '`' | '*' | '_' | '$' => self.quoted(place, key as u8, is_around).map(inline),
            '(' | ')' | 'b' => self.bracketed(place, (b'(', b')'), is_around).map(inline),
            '[' | ']' => self.bracketed(place, (b'[', b']'), is_around).map(inline),
            '{' | '}' | 'B' => self.bracketed(place, (b'{', b'}'), is_around).map(inline),
            _ => None,
        }
    }

    fn word_object(self, place: usize, is_big: bool, is_around: bool) -> Option<Range<usize>> {
        let line = self.line(place);
        if place >= line.end {
            return None;
        }
        let forward = |mut place: usize, wanted: Kind| {
            while place < line.end && self.kind(place, is_big) == wanted {
                place = self.after(place);
            }
            place
        };
        let backward = |mut place: usize, wanted: Kind| {
            while place > line.start && self.kind(self.before(place), is_big) == wanted {
                place = self.before(place);
            }
            place
        };
        let kind = self.kind(place, is_big);
        let (start, end) = (backward(place, kind), forward(place, kind));
        if !is_around || end == line.end && kind == Kind::Blank {
            return Some(start..end);
        }
        if kind == Kind::Blank {
            return Some(start..forward(end, self.kind(end, is_big)));
        }
        // The space behind a word goes with it, or else the one in front.
        let behind = forward(end, Kind::Blank);
        Some(if behind > end { start..behind } else { backward(start, Kind::Blank)..end })
    }

    fn paragraph_object(self, place: usize, is_around: bool) -> Option<Object> {
        if self.len() == 0 {
            return None;
        }
        let line = self.line(place);
        let is_blank = line.is_empty();
        let mut start = line.start;
        while start > 0 && self.line(start - 1).is_empty() == is_blank {
            start = self.line(start - 1).start;
        }
        let extend = |mut end: usize, is_blank: bool| {
            while end < self.len() && self.line(end).is_empty() == is_blank {
                end = self.line(end).next;
            }
            end
        };
        let end = extend(line.next, is_blank);
        Some((start..if is_around { extend(end, !is_blank) } else { end }, true))
    }

    /// Between quotes, or the signs around **bold** and other words in Markdown.
    fn quoted(self, place: usize, sign: u8, is_around: bool) -> Option<Range<usize>> {
        let line = self.line(place);
        let bytes = self.0.as_bytes();
        let mut signs: Vec<Range<usize>> = Vec::new();
        for index in (line.start..line.end).filter(|index| bytes[*index] == sign) {
            match signs.last_mut() {
                // `**bold**` stands between two times two.
                Some(last) if last.end == index && b"*_$".contains(&sign) => last.end += 1,
                _ => signs.push(index..index + 1),
            }
        }
        let pair = signs.as_chunks::<2>().0.iter().find(|pair| place < pair[1].end)?;
        Some(if is_around { pair[0].start..pair[1].end } else { pair[0].end..pair[1].start })
    }

    fn bracketed(self, place: usize, (open, close): (u8, u8), is_around: bool) -> Option<Range<usize>> {
        let bytes = self.0.as_bytes();
        let mut depth = 0;
        let start = (0..=place.min(self.len().checked_sub(1)?)).rev().find(|index| {
            depth += i32::from(bytes[*index] == close && *index != place) - i32::from(bytes[*index] == open);
            depth < 0
        })?;
        let end = self.partner(start, close, true)?;
        Some(if is_around { start..end + 1 } else { start + 1..end })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn take(text: &str, key: char, place: usize) -> (&str, &str) {
        let part = |is_around| Text(text).object(key, place, is_around).map_or("nothing", |(range, _)| &text[range]);
        (part(false), part(true))
    }

    #[test]
    fn words_go_with_one_space() {
        assert_eq!(take("one two  three", 'w', 5), ("two", "two  "));
        assert_eq!(take("one two", 'w', 5), ("two", " two"));
        assert_eq!(take("one two", 'w', 3), (" ", " two"));
        assert_eq!(take("a-b c", 'W', 0), ("a-b", "a-b "));
        assert_eq!(take("a\n", 'w', 1), ("nothing", "nothing"));
    }

    #[test]
    fn brackets_and_quotes_lie_around_the_cursor() {
        assert_eq!(take("f(a, (b), c)", 'b', 9), ("a, (b), c", "(a, (b), c)"));
        assert_eq!(take("f(a, (b), c)", '(', 5), ("b", "(b)"));
        assert_eq!(take("a **b** *c*", '*', 9), ("c", "*c*"));
        assert_eq!(take("a", '{', 0), ("nothing", "nothing"));
    }

    #[test]
    fn paragraphs_are_made_of_lines() {
        assert_eq!(take("a\nb\n\n\nc", 'p', 2), ("a\nb\n", "a\nb\n\n\n"));
        assert_eq!(take("a\n\n\nc", 'p', 3), ("\n\n", "\n\nc"));
    }
}
