//! Paragraphs, brackets and single letters.

use super::Text;

impl Text<'_> {
    /// The next empty line above or below.
    pub fn paragraph(self, from: usize, is_forward: bool) -> usize {
        let mut start = self.line(from).start;
        let mut has_left_blank = false;
        loop {
            let line = self.line(start);
            if line.is_empty() && has_left_blank {
                return start;
            }
            has_left_blank |= !line.is_empty();
            if is_forward {
                if line.is_last() {
                    return self.len();
                }
                start = line.next;
            } else if start > 0 {
                start = self.line(start - 1).start;
            } else {
                return 0;
            }
        }
    }

    /// The place of a letter on the same line, or right in front of it for `t` and `T`.
    pub fn find(self, wanted: char, from: usize, is_forward: bool, stops_before: bool, count: usize) -> Option<usize> {
        let line = self.line(from);
        let wanted = wanted.to_string();
        let (mut place, mut left) = (from, count.max(1));
        while left > 0 {
            let next = if is_forward { self.after(place) } else { self.before(place) };
            let is_inside = if is_forward { next < line.end } else { place > line.start };
            if !is_inside {
                return None;
            }
            place = next;
            left -= usize::from(self.0[place..self.after(place)] == wanted);
        }
        Some(match (stops_before, is_forward) {
            (false, _) => place,
            (true, true) => self.before(place),
            (true, false) => self.after(place),
        })
    }

    /// The other half of the next bracket on the line.
    pub fn matching_bracket(self, from: usize) -> Option<usize> {
        let end = self.line(from).end;
        let bytes = self.0.as_bytes();
        (from..end).find_map(|start| {
            let (partner, is_forward) = match bytes[start] {
                b'(' => (b')', true),
                b'[' => (b']', true),
                b'{' => (b'}', true),
                b')' => (b'(', false),
                b']' => (b'[', false),
                b'}' => (b'{', false),
                _ => return None,
            };
            Some(self.partner(start, partner, is_forward))
        })?
    }

    pub(super) fn partner(self, start: usize, partner: u8, is_forward: bool) -> Option<usize> {
        let bytes = self.0.as_bytes();
        let own = bytes[start];
        let mut depth = 0;
        let mut closes = |place: &usize| {
            depth += i32::from(bytes[*place] == own) - i32::from(bytes[*place] == partner);
            depth == 0
        };
        if is_forward { (start..bytes.len()).find(&mut closes) } else { (0..=start).rev().find(&mut closes) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn brackets_know_each_other() {
        let text = Text("f(a, (b)) [c");
        assert_eq!([0, 1, 7, 8].map(|from| text.matching_bracket(from)), [Some(8), Some(8), Some(5), Some(1)]);
        assert_eq!((text.matching_bracket(9), text.matching_bracket(11)), (None, None));
    }

    #[test]
    fn letters_are_found_on_their_line_only() {
        let text = Text("aäbäb\nb");
        assert_eq!(text.find('ä', 0, true, false, 2), Some(4));
        assert_eq!((text.find('ä', 0, true, true, 2), text.find('b', 6, true, false, 1)), (Some(3), None));
        assert_eq!((text.find('b', 6, false, true, 1), text.find('b', 8, false, false, 1)), (Some(4), None));
    }
}
