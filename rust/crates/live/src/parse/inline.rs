//! Parts within a line.

use super::{Kind, Part, Reader};
use pulldown_cmark::{Event, LinkType, Tag};
use std::ops::Range;

impl Reader<'_> {
    pub(super) fn open(&mut self, tag: &Tag<'_>, range: Range<usize>) {
        let source = &self.text[range.clone()];
        let kind = match tag {
            Tag::Strong => Kind::Styled { class: "strong", signs: 2 },
            Tag::Emphasis => Kind::Styled { class: "em", signs: 1 },
            Tag::Strikethrough => Kind::Styled { class: "strike", signs: if source.starts_with("~~") { 2 } else { 1 } },
            Tag::Link { link_type, dest_url, .. } => Kind::Link {
                class: "link",
                label: label(*link_type, source, range.start),
                target: dest_url.to_string(),
            },
            _ => return,
        };
        let mut part = Part::new(range.clone(), kind);
        // `***both***` is one inside of the other, and all its stars belong together.
        if let Some(outer) = self.open.last().map(|index| &self.parts[*index])
            && let Kind::Styled { signs, .. } = outer.kind
            && (outer.range.start + signs, outer.range.end) == (range.start, range.end + signs)
        {
            part.touch = outer.touch.clone();
        }
        self.open.push(self.parts.len());
        self.parts.push(part);
    }

    pub(super) fn close(&mut self) {
        self.open.pop();
    }

    /// Something that has nothing inside.
    pub(super) fn word(&mut self, event: &Event<'_>, range: Range<usize>) {
        let source = &self.text[range.clone()];
        let kind = match event {
            // Around an inner link, the end of the label was only a guess.
            Event::Text(_) | Event::SoftBreak | Event::HardBreak => return self.escape(range.start),
            Event::Code(_) => {
                let signs = source.len() - source.trim_start_matches('`').len();
                Kind::Styled { class: "code", signs }
            }
            Event::InlineMath(_) => Kind::Formula { is_display: false },
            Event::DisplayMath(_) => Kind::Formula { is_display: true },
            Event::InlineHtml(html) if html.starts_with("<!--") => Kind::Comment,
            Event::InlineHtml(_) => Kind::Html,
            Event::FootnoteReference(_) => return self.footnote(range),
            _ => return,
        };
        self.parts.push(Part::new(range, kind));
    }

    /// `[^1]`, where it is mentioned and where it is explained.
    pub(super) fn footnote(&mut self, range: Range<usize>) {
        let source = &self.text[range.start..];
        if let Some(end) = source.find(']').filter(|end| *end > 2 && source.starts_with("[^")) {
            let label = range.start + 2..range.start + end;
            let kind = Kind::Link { class: "footnote", label, target: String::new() };
            self.parts.push(Part::new(range.start..range.start + end + 1, kind));
        }
    }

    /// The parser reports `\*` as words that begin behind the backslash.
    fn escape(&mut self, start: usize) {
        let is_escaped = self.text[..start].ends_with('\\')
            && self.text[start..].starts_with(|char: char| char.is_ascii_punctuation());
        if is_escaped {
            self.parts.push(Part::new(start - 1..start + 1, Kind::Escape));
        }
    }
}

/// The part of a link that is read.
fn label(kind: LinkType, source: &str, start: usize) -> Range<usize> {
    let end = source.len();
    let label = match kind {
        LinkType::WikiLink { .. } => {
            let from = source.find('|').filter(|pipe| pipe + 3 < end).map_or(2, |pipe| pipe + 1);
            from..end.saturating_sub(2)
        }
        LinkType::Autolink | LinkType::Email => 1..end - 1,
        _ => 1..closing_bracket(source).unwrap_or(end),
    };
    if label.start >= label.end { start..start + end } else { start + label.start..start + label.end }
}

/// Where the `]` is that belongs to the first `[`.
fn closing_bracket(source: &str) -> Option<usize> {
    let mut depth = 0;
    let mut is_escaped = false;
    for (index, char) in source.char_indices() {
        match char {
            _ if is_escaped => is_escaped = false,
            '\\' => is_escaped = true,
            '[' => depth += 1,
            ']' if depth == 1 => return Some(index),
            ']' => depth -= 1,
            _ => {}
        }
    }
    None
}

/// Adds what the parser does not know: `==marked==` and `#tags`.
pub fn find(text: &str, parts: &mut Vec<Part>) {
    let is_taken = |part: &&Part| {
        part.is_solid()
            || matches!(part.kind, Kind::Link { .. } | Kind::Picture | Kind::Html | Kind::Callout)
            || matches!(part.kind, Kind::Styled { class: "code", .. })
    };
    let mut taken: Vec<Range<usize>> = parts.iter().filter(is_taken).map(|part| part.range.clone()).collect();
    taken.sort_unstable_by_key(|range| range.start);
    let is_free = |offset: usize| {
        let before = taken.partition_point(|range| range.start <= offset);
        !taken[..before].iter().rev().take(4).any(|range| range.contains(&offset))
    };
    let mut found = Vec::new();
    let mut start = 0;
    for line in text.split('\n') {
        let mut position = 0;
        while let Some(length) = line[position..].find("==").and_then(|offset| {
            position += offset;
            marked(&line[position..])
        }) {
            let range = start + position..start + position + length;
            if length > 4 && is_free(range.start) && is_free(range.end - 1) {
                found.push(Part::new(range, Kind::Styled { class: "marked", signs: 2 }));
            }
            position += length;
        }
        for (index, _) in line.match_indices('#') {
            let is_start = line[..index].chars().next_back().is_none_or(char::is_whitespace);
            if let Some(length) = tag(&line[index..]).filter(|_| is_start && is_free(start + index)) {
                found.push(Part::new(start + index..start + index + length, Kind::Tag));
            }
        }
        start += line.len() + 1;
    }
    if !found.is_empty() {
        parts.append(&mut found);
        parts.sort_by_key(|part| (part.range.start, std::cmp::Reverse(part.range.end)));
    }
}

/// The length of the `==words==` that `text` begins with, or 2 to look behind these signs.
fn marked(text: &str) -> Option<usize> {
    let inner = text.get(2..)?;
    let end = inner.find('=')?;
    Some(if end > 0 && inner[end..].starts_with("==") { end + 4 } else { 2 })
}

fn tag(text: &str) -> Option<usize> {
    let name = &text[1..];
    let length = name.find(|char: char| !(char.is_alphanumeric() || "_/-".contains(char))).unwrap_or(name.len());
    name.starts_with(char::is_alphabetic).then_some(1 + length)
}

#[cfg(test)]
mod tests {
    use super::super::*;

    fn parts(text: &str) -> Vec<(&str, Kind)> {
        Note::of(text, true).parts.into_iter().map(|part| (&text[part.range], part.kind)).collect()
    }

    #[test]
    fn signs_are_measured() {
        let styled = |class, signs| Kind::Styled { class, signs };
        assert_eq!(
            parts("**a *b*** ~~c~~ ``d`` ==e=="),
            [
                ("**a *b***", styled("strong", 2)),
                ("*b*", styled("em", 1)),
                ("~~c~~", styled("strike", 2)),
                ("``d``", styled("code", 2)),
                ("==e==", styled("marked", 2)),
            ]
        );
    }

    #[test]
    fn both_styles_are_touched_together() {
        let note = Note::of("***a***", true);
        assert!(note.parts.iter().all(|part| part.touch == (0..7)), "{note:?}");
    }

    #[test]
    fn links_know_their_label() {
        let text = "[a *b*](c.md) [[N|n]] [[Mimas]] <https://a.b> [^1]\n\n[^1]: x";
        let labels: Vec<&str> = Note::of(text, true)
            .parts
            .into_iter()
            .filter_map(|part| if let Kind::Link { label, .. } = part.kind { Some(&text[label]) } else { None })
            .collect();
        assert_eq!(labels, ["a *b*", "n", "Mimas", "https://a.b", "1", "1"]);
    }

    #[test]
    fn tags_and_marks_stay_out_of_code_and_links() {
        assert_eq!(parts("#ring/a x#y `#b` [#c](d) `==e==`").iter().filter(|part| part.1 == Kind::Tag).count(), 1);
        assert_eq!(parts("a == b = c").len(), 0);
    }

    #[test]
    fn escaped_signs_are_found() {
        assert_eq!(parts(r"a \*b\* c"), [(r"\*", Kind::Escape), (r"\*", Kind::Escape)]);
    }

    #[test]
    fn formulas_and_pictures_are_one_part() {
        let text = "$x_1$ and $$y$$ ![a *b*](c.png) ![[d.pdf#page=2]]";
        let formula = |is_display| Kind::Formula { is_display };
        assert_eq!(
            parts(text),
            [
                ("$x_1$", formula(false)),
                ("$$y$$", formula(true)),
                ("![a *b*](c.png)", Kind::Picture),
                ("![[d.pdf#page=2]]", Kind::Picture),
            ]
        );
    }
}
