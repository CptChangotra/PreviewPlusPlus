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

/// The same, one string per line. A span that crosses lines is closed and opened again.
pub fn to_html_lines(text: &str, spans: &[Span]) -> Vec<String> {
    let mut lines = Vec::new();
    let mut start = 0;
    let mut first = 0;
    for line in text.split('\n') {
        let end = start + line.len();
        while spans.get(first).is_some_and(|(range, _)| range.end <= start) {
            first += 1;
        }
        let here = spans[first..].iter().take_while(|(range, _)| range.start < end);
        let clipped = here.map(|(range, token)| (range.start.max(start) - start..range.end.min(end) - start, *token));
        let clipped: Vec<Span> = clipped.filter(|(range, _)| !range.is_empty()).collect();
        lines.push(to_html(line, &clipped));
        start = end + 1;
    }
    lines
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
        let lines = to_html_lines("a /*\n\nb*/ c", &[(2..9, Token::Comment)]);
        assert_eq!(lines, ["a <span class=\"hl-comment\">/*</span>", "", "<span class=\"hl-comment\">b*/</span> c"]);
    }
}
