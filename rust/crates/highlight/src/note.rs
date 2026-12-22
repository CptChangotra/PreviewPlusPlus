//! Colours the source of a note while it is being written.

use crate::{Span, Token, code};

/// Works line by line, so typing in a long note stays quick.
pub fn spans(text: &str) -> Vec<Span> {
    let mut spans = Vec::new();
    let mut fence: Option<Fence> = None;
    let mut in_math = false;
    let mut start = 0;
    for line in text.split_inclusive('\n') {
        let content = line.trim_end_matches(['\n', '\r']);
        let trimmed = content.trim_start();
        let whole = start..start + content.len();
        if let Some(open) = &fence {
            if trimmed.starts_with(&open.marker) && trimmed.trim_end().chars().all(|c| open.marker.starts_with(c)) {
                spans.extend(shifted(code::spans(&open.language, &text[open.body..start]), open.body));
                spans.push((whole, Token::Marker));
                fence = None;
            }
        } else if in_math {
            in_math = trimmed.trim_end() != "$$";
            spans.push((whole, if in_math { Token::Math } else { Token::Marker }));
        } else if let Some(marker) = fence_marker(trimmed) {
            let language = trimmed[marker.len()..].trim().split([' ', ',', '{']).next().unwrap_or_default().to_owned();
            fence = Some(Fence { marker, language, body: start + line.len() });
            spans.push((whole, Token::Marker));
        } else if trimmed.trim_end() == "$$" {
            in_math = true;
            spans.push((whole, Token::Marker));
        } else {
            line_spans(content, start, &mut spans);
        }
        start += line.len();
    }
    if let Some(open) = fence {
        let body = open.body.min(text.len());
        spans.extend(shifted(code::spans(&open.language, &text[body..]), body));
    }
    spans.retain(|(range, _)| !range.is_empty());
    spans
}

struct Fence {
    marker: String,
    language: String,
    /// Where the code begins.
    body: usize,
}

fn fence_marker(line: &str) -> Option<String> {
    let char = line.chars().next().filter(|c| matches!(c, '`' | '~'))?;
    let length = line.len() - line.trim_start_matches(char).len();
    (length >= 3 && !line[length..].contains('`')).then(|| line[..length].to_owned())
}

fn shifted(spans: Vec<Span>, by: usize) -> impl Iterator<Item = Span> {
    spans.into_iter().map(move |(range, token)| (range.start + by..range.end + by, token))
}

fn line_spans(line: &str, start: usize, spans: &mut Vec<Span>) {
    let indent = line.len() - line.trim_start().len();
    let body = &line[indent..];
    let hashes = body.len() - body.trim_start_matches('#').len();
    if (1..=6).contains(&hashes) && body[hashes..].starts_with(' ') {
        spans.push((start + indent..start + line.len(), Token::Heading));
        return;
    }
    let marker = block_marker(body);
    if marker > 0 {
        spans.push((start + indent..start + indent + marker, Token::Marker));
    }
    inline_spans(&body[marker..], start + indent + marker, spans);
}

/// The length of a list bullet, a checkbox or a quote mark.
fn block_marker(body: &str) -> usize {
    for checkbox in ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] "] {
        if body.starts_with(checkbox) {
            return checkbox.len();
        }
    }
    if ["- ", "* ", "+ ", "> "].iter().any(|marker| body.starts_with(marker)) {
        return 2;
    }
    let digits = body.len() - body.trim_start_matches(|c: char| c.is_ascii_digit()).len();
    if digits > 0 && [". ", ") "].iter().any(|end| body[digits..].starts_with(end)) { digits + 2 } else { 0 }
}

/// Pairs that surround inline text, longest first.
const PAIRS: [(&str, &str, Token); 9] = [
    ("![[", "]]", Token::Link),
    ("[[", "]]", Token::Link),
    ("$$", "$$", Token::Math),
    ("**", "**", Token::Strong),
    ("__", "__", Token::Strong),
    ("`", "`", Token::Code),
    ("$", "$", Token::Math),
    ("*", "*", Token::Emphasis),
    ("_", "_", Token::Emphasis),
];

fn inline_spans(text: &str, start: usize, spans: &mut Vec<Span>) {
    let mut position = 0;
    while let Some(next) = text[position..].chars().next() {
        let rest = &text[position..];
        let after_space = text[..position].chars().next_back().is_none_or(char::is_whitespace);
        let found = if next == '\\' {
            position += 1 + rest[1..].chars().next().map_or(0, char::len_utf8);
            continue;
        } else if next == '#' && after_space {
            tag(rest).map(|length| (length, Token::Tag))
        } else if next == '[' && !rest.starts_with("[[") || rest.starts_with("![") && !rest.starts_with("![[") {
            link(rest).map(|length| (length, Token::Link))
        } else {
            pair(rest, after_space)
        };
        if let Some((length, token)) = found {
            spans.push((start + position..start + position + length, token));
            position += length;
        } else {
            position += next.len_utf8();
        }
    }
}

fn pair(rest: &str, after_space: bool) -> Option<(usize, Token)> {
    let (open, close, token) = PAIRS.into_iter().find(|(open, ..)| rest.starts_with(open))?;
    let inner = &rest[open.len()..];
    let end = inner.find(close)?;
    let content = &inner[..end];
    // "5 * 3 * 2", "snake_case_name" and "$5 and $6" are not markup.
    let is_tight = !content.is_empty() && !content.starts_with(' ') && !content.ends_with(' ');
    let is_free = open != "_" && open != "__" || after_space;
    (is_free && (is_tight || token == Token::Link || token == Token::Code))
        .then_some((open.len() + end + close.len(), token))
}

fn tag(rest: &str) -> Option<usize> {
    let name = &rest[1..];
    let length = name.find(|c: char| !(c.is_alphanumeric() || "_/-".contains(c))).unwrap_or(name.len());
    name.starts_with(char::is_alphabetic).then_some(1 + length)
}

/// `[text](target)` or `![text](target)`.
fn link(rest: &str) -> Option<usize> {
    let middle = rest.find("](")?;
    let end = rest[middle..].find(')')?;
    Some(middle + end + 1)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn colored(text: &str) -> Vec<(&str, Token)> {
        spans(text).into_iter().map(|(range, token)| (&text[range], token)).collect()
    }

    #[test]
    fn colours_inline_markup() {
        assert_eq!(
            colored("- a **bold** $x^2$ [[Note|n]] [t](u) `c` #tag/ä"),
            [
                ("- ", Token::Marker),
                ("**bold**", Token::Strong),
                ("$x^2$", Token::Math),
                ("[[Note|n]]", Token::Link),
                ("[t](u)", Token::Link),
                ("`c`", Token::Code),
                ("#tag/ä", Token::Tag),
            ]
        );
    }

    #[test]
    fn leaves_ordinary_text_alone() {
        assert!(colored("5 * 3 * 2 snake_case_name a#b \\*no\\* it costs $5 or $6").is_empty());
    }

    #[test]
    fn colours_code_in_its_own_language() {
        assert_eq!(
            colored("```rust\nlet a;\n```\n# T"),
            [("```rust", Token::Marker), ("let", Token::Keyword), ("```", Token::Marker), ("# T", Token::Heading)]
        );
        assert_eq!(colored("```py\nif").len(), 2, "also before the block is closed");
    }

    #[test]
    fn spans_never_overlap() {
        let text = "# h\n$$\na_b\n$$\n> **a *b* c** ü\n1. [x](y)\n~~~\n~~~\n$$";
        let spans = spans(text);
        assert!(spans.windows(2).all(|pair| pair[0].0.end <= pair[1].0.start), "{spans:?}");
    }
}
