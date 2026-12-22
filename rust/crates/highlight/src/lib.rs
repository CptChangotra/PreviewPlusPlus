//! Finds the parts of source text worth colouring.
//!
//! No dependencies and no I/O: the server uses it for rendered notes, and the UI runs
//! it as WebAssembly on every keystroke.

pub mod code;
mod language;
pub mod note;

use std::ops::Range;

/// A coloured stretch of text, in bytes. Spans are in order and never overlap.
pub type Span = (Range<usize>, Token);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Token {
    Keyword,
    Text,
    Number,
    Comment,
    Heading,
    Strong,
    Emphasis,
    Link,
    Tag,
    Math,
    Code,
    /// Characters that shape the text but are not part of it, such as `**`.
    Marker,
}

impl Token {
    /// The CSS class that carries the colour.
    pub const fn class(self) -> &'static str {
        match self {
            Self::Keyword => "hl-keyword",
            Self::Text => "hl-text",
            Self::Number => "hl-number",
            Self::Comment => "hl-comment",
            Self::Heading => "hl-heading",
            Self::Strong => "hl-strong",
            Self::Emphasis => "hl-emphasis",
            Self::Link => "hl-link",
            Self::Tag => "hl-tag",
            Self::Math => "hl-math",
            Self::Code => "hl-code",
            Self::Marker => "hl-marker",
        }
    }
}

/// Escaped HTML with a `<span>` around every coloured part.
pub fn to_html(text: &str, spans: &[Span]) -> String {
    let mut html = String::with_capacity(text.len() * 2);
    let mut position = 0;
    for (range, token) in spans {
        escape(&text[position..range.start], &mut html);
        html.push_str("<span class=\"");
        html.push_str(token.class());
        html.push_str("\">");
        escape(&text[range.clone()], &mut html);
        html.push_str("</span>");
        position = range.end;
    }
    escape(&text[position..], &mut html);
    html
}

/// A CSS class for a stretch of text, on top of its colour. Marks may overlap.
pub type Mark = (Range<usize>, &'static str);

/// The same, one string per line. A span that crosses lines is closed and opened again.
pub fn to_html_lines(text: &str, spans: &[Span], marks: &[Mark]) -> Vec<String> {
    let mut lines = Vec::new();
    let mut start = 0;
    let mut first = 0;
    for line in text.split('\n') {
        let end = start + line.len();
        while spans.get(first).is_some_and(|(range, _)| range.end <= start) {
            first += 1;
        }
        let clip = |range: &Range<usize>| {
            let clipped = range.start.clamp(start, end) - start..range.end.clamp(start, end) - start;
            (!clipped.is_empty()).then_some(clipped)
        };
        let here = spans[first..].iter().take_while(|(range, _)| range.start < end);
        let spans: Vec<Span> = here.filter_map(|(range, token)| Some((clip(range)?, *token))).collect();
        let marks: Vec<Mark> = marks.iter().filter_map(|(range, class)| Some((clip(range)?, *class))).collect();
        lines.push(if marks.is_empty() { to_html(line, &spans) } else { to_marked_html(line, &spans, &marks) });
        start = end + 1;
    }
    lines
}

/// Every piece between two borders gets the classes of all that covers it.
fn to_marked_html(text: &str, spans: &[Span], marks: &[Mark]) -> String {
    let ranges = || spans.iter().map(|(range, _)| range).chain(marks.iter().map(|(range, _)| range));
    let mut borders: Vec<usize> = ranges().flat_map(|range| [range.start, range.end]).chain([0, text.len()]).collect();
    borders.sort_unstable();
    borders.dedup();
    let mut html = String::with_capacity(text.len() * 2);
    for piece in borders.windows(2) {
        let covers = |range: &Range<usize>| range.start <= piece[0] && piece[1] <= range.end;
        let color = spans.iter().find(|(range, _)| covers(range)).map(|(_, token)| token.class());
        let classes: Vec<&str> =
            color.into_iter().chain(marks.iter().filter(|(range, _)| covers(range)).map(|(_, class)| *class)).collect();
        if classes.is_empty() {
            escape(&text[piece[0]..piece[1]], &mut html);
        } else {
            html.push_str(&format!("<span class=\"{}\">", classes.join(" ")));
            escape(&text[piece[0]..piece[1]], &mut html);
            html.push_str("</span>");
        }
    }
    html
}

fn escape(text: &str, html: &mut String) {
    for char in text.chars() {
        match char {
            '&' => html.push_str("&amp;"),
            '<' => html.push_str("&lt;"),
            '>' => html.push_str("&gt;"),
            '"' => html.push_str("&quot;"),
            char => html.push(char),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn html_is_escaped_inside_and_outside_spans() {
        assert_eq!(to_html("<a> & b", &[(0..3, Token::Link)]), "<span class=\"hl-link\">&lt;a&gt;</span> &amp; b");
    }

    #[test]
    fn spans_across_lines_are_split() {
        let lines = to_html_lines("a /*\n\nb*/ c", &[(2..9, Token::Comment)], &[]);
        assert_eq!(lines, ["a <span class=\"hl-comment\">/*</span>", "", "<span class=\"hl-comment\">b*/</span> c"]);
    }

    #[test]
    fn marks_lie_on_top_of_colours() {
        let lines = to_html_lines("ab\ncd", &[(1..4, Token::Math)], &[(4..5, "wrong")]);
        assert_eq!(
            lines,
            ["a<span class=\"hl-math\">b</span>", "<span class=\"hl-math\">c</span><span class=\"wrong\">d</span>"]
        );
        let both = to_html_lines("abc", &[(0..3, Token::Math)], &[(1..2, "wrong")]);
        assert_eq!(both[0].matches("hl-math").count(), 3);
        assert!(both[0].contains("<span class=\"hl-math wrong\">b</span>"));
    }
}
