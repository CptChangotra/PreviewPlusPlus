//! What was written in Insert mode, for `.` to write it again.

use crate::notes::editor::Editor;
use latex::formula_at;
use leptos::prelude::*;

impl Editor {
    /// The end of what was written from `start` on. Brackets that were added behind the cursor belong to it.
    pub(super) fn end_of_formula(self, start: usize, end: usize) -> usize {
        self.document.text.with_untracked(|text| end_of_typed(text, start, end))
    }
}

/// Swift: MathEquation.closing
fn end_of_typed(text: &str, start: usize, end: usize) -> usize {
    let Some(formula) = formula_at(text, end) else { return end };
    if formula.range.start >= start {
        return formula.range.end;
    }
    let bytes = text.as_bytes();
    let (mut depth, mut place, mut last) = (0, start, end);
    while place < formula.content.end {
        match bytes[place] {
            b'\\' => place += 1,
            b'{' => depth += 1,
            b'}' if depth > 0 => {
                depth -= 1;
                // `\frac{a}{b}` has more than one part.
                if depth == 0 && place >= end {
                    last = place + 1;
                    if bytes.get(last) != Some(&b'{') {
                        break;
                    }
                }
            }
            _ => {}
        }
        place += 1;
        if place >= end && depth == 0 && bytes.get(place) != Some(&b'{') {
            break;
        }
    }
    last
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn brackets_behind_the_cursor_belong_to_it() {
        // Between the bars is what was typed.
        for (text, expected) in [
            (r"a |$x|$ b", r"$x$"),
            (r"$|\sqrt{a|} + b$", r"\sqrt{a}"),
            (r"$|\frac{a|}{} + b$", r"\frac{a}{}"),
            (r"$a |+ b|$", "+ b"),
            ("|plain| text", "plain"),
        ] {
            let start = text.find('|').unwrap();
            let end = text.rfind('|').unwrap() - 1;
            let text = text.replace('|', "");
            assert_eq!(&text[start..end_of_typed(&text, start, end)], expected);
        }
    }
}
