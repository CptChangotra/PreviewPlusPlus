//! Finds the parts of a note.

mod blocks;
mod inline;
mod lines;

use pulldown_cmark::{Event, Parser, Tag, TagEnd};
use std::ops::Range;

/// A part of a note. Parts may lie within each other.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Part {
    pub range: Range<usize>,
    /// Its signs show while the cursor touches this. More than `range` for `***both***`.
    pub touch: Range<usize>,
    pub kind: Kind,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Kind {
    // Within a line:
    /// Words between two equal signs, such as `**`, which are `signs` bytes long.
    Styled {
        class: &'static str,
        signs: usize,
    },
    /// Only the label is seen.
    Link {
        class: &'static str,
        label: Range<usize>,
        target: String,
    },
    Tag,
    Formula {
        is_display: bool,
    },
    /// Any embedded file.
    Picture,
    Escape,
    Html,
    Comment,

    // Whole lines:
    Heading {
        level: usize,
    },
    Rule,
    Quote,
    Item(Item),
    /// All lines of a coloured box.
    Callout,
    Code {
        language: String,
        is_fenced: bool,
    },
    HtmlBlock,
    Properties,
    /// How each column is aligned: `""`, `"center"` or `"right"`. The head starts at `head`.
    Table {
        columns: Vec<&'static str>,
        head: usize,
    },
}

/// The start of a line in a list.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item {
    pub depth: usize,
    pub indent: usize,
    /// The length of the bullet or number, with the space behind it.
    pub marker: usize,
    pub is_ordered: bool,
    /// Whether the task is done, for tasks.
    pub task: Option<bool>,
}

impl Part {
    fn new(range: Range<usize>, kind: Kind) -> Self {
        Self { touch: range.clone(), range, kind }
    }

    const fn contains(&self, position: usize) -> bool {
        self.range.start <= position && position <= self.range.end
    }

    /// Whether nothing within is Markdown any more.
    fn is_solid(&self) -> bool {
        matches!(
            self.kind,
            Kind::Code { .. }
                | Kind::HtmlBlock
                | Kind::Properties
                | Kind::Table { .. }
                | Kind::Comment
                | Kind::Formula { .. }
        )
    }
}

/// A note that has been read.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Note {
    pub(crate) parts: Vec<Part>,
    /// Where each line starts.
    pub(crate) lines: Vec<usize>,
}

impl Note {
    /// `with_html` decides whether HTML is part of the page or only text.
    pub fn of(text: &str, with_html: bool) -> Self {
        let mut reader = Reader { text, with_html, ..Reader::default() };
        reader.read(0);
        let mut parts = reader.parts;
        lines::find(text, &mut parts);
        inline::find(text, &mut parts);
        Self { parts, lines: line_starts(text) }
    }

    /// One line on its own, such as the cell of a table, where a `#` is only a `#`.
    pub(crate) fn of_words(text: &str) -> Self {
        let mut reader = Reader { text, ..Reader::default() };
        reader.read(0);
        let mut parts = reader.parts;
        parts.retain(|part| {
            matches!(part.kind, Kind::Styled { .. } | Kind::Link { .. } | Kind::Formula { .. } | Kind::Escape)
        });
        inline::find(text, &mut parts);
        parts.retain(|part| part.kind != Kind::Tag);
        Self { parts, lines: vec![0] }
    }

    /// Where words are marked, as in `==these==`. The Markdown parser itself does not know that.
    pub fn marked(&self) -> impl Iterator<Item = Range<usize>> {
        let marked = self.parts.iter().filter(|part| matches!(part.kind, Kind::Styled { class: "marked", .. }));
        marked.map(|part| part.range.clone())
    }

    /// Where the link at a position leads to. The end of its last letter counts as well.
    pub fn link_at(&self, position: usize) -> Option<&str> {
        self.parts.iter().filter(|part| part.contains(position)).find_map(|part| match &part.kind {
            Kind::Link { target, .. } if !target.is_empty() => Some(target.as_str()),
            _ => None,
        })
    }

    /// The `#tag` at a position.
    pub fn tag_at(&self, position: usize) -> Option<Range<usize>> {
        self.parts.iter().find(|part| part.kind == Kind::Tag && part.contains(position)).map(|part| part.range.clone())
    }

    /// Whether what is written at a position is code, where a star is only a star.
    pub fn is_code(&self, position: usize) -> bool {
        let is_code = |kind: &Kind| matches!(kind, Kind::Code { .. } | Kind::Styled { class: "code", .. });
        self.parts.iter().any(|part| is_code(&part.kind) && part.range.start < position && position < part.range.end)
    }

    /// The lines of the code whose block starts at `start`, without its fences.
    pub fn code_at(&self, start: usize) -> Option<Range<usize>> {
        let is_block = |part: &&Part| matches!(part.kind, Kind::Code { .. }) && part.range.start == start;
        let lines = self.parts.iter().find(is_block).map(|part| self.line_at(start)..self.line_at(part.range.end))?;
        (lines.len() > 1).then(|| self.lines[lines.start + 1]..self.lines[lines.end] - 1)
    }

    pub(crate) fn line_at(&self, offset: usize) -> usize {
        self.lines.partition_point(|&start| start <= offset).saturating_sub(1)
    }
}

fn line_starts(text: &str) -> Vec<usize> {
    std::iter::once(0).chain(text.match_indices('\n').map(|(index, _)| index + 1)).collect()
}

/// Goes through what the Markdown parser reports.
#[derive(Default)]
struct Reader<'a> {
    text: &'a str,
    with_html: bool,
    parts: Vec<Part>,
    /// What is open around the current event, as indices into `parts`.
    open: Vec<usize>,
    quotes: usize,
    lists: usize,
    in_picture: usize,
    /// Inside a block whose words are not Markdown.
    in_block: bool,
}

impl Reader<'_> {
    /// Reads from the start of the line at `from`.
    fn read(&mut self, from: usize) {
        self.open.clear();
        (self.quotes, self.lists, self.in_picture, self.in_block) = (0, 0, 0, false);
        let mut options = crate::options();
        if from > 0 {
            options.remove(pulldown_cmark::Options::ENABLE_YAML_STYLE_METADATA_BLOCKS);
        }
        for (event, range) in Parser::new_ext(&self.text[from..], options).into_offset_iter() {
            if let Some(next) = self.event(event, range.start + from..range.end + from) {
                // A block of code that is still being written must not swallow the rest of the note.
                return self.read(next);
            }
        }
    }

    /// Returns where to go on instead, if not right behind.
    fn event(&mut self, event: Event<'_>, range: Range<usize>) -> Option<usize> {
        match event {
            Event::End(TagEnd::Image) => self.in_picture -= 1,
            Event::Start(Tag::Image { .. }) => {
                self.in_picture += 1;
                if self.in_picture == 1 {
                    self.parts.push(Part::new(range, Kind::Picture));
                }
            }
            _ if self.in_picture > 0 => {}
            Event::Start(Tag::BlockQuote(_)) => self.quotes += 1,
            Event::End(TagEnd::BlockQuote(_)) => self.quotes -= 1,
            Event::Start(Tag::List(_)) => self.lists += 1,
            Event::End(TagEnd::List(_)) => self.lists -= 1,
            Event::Start(Tag::CodeBlock(_) | Tag::HtmlBlock | Tag::MetadataBlock(_)) => {
                self.in_block = true;
                return self.block(&event, range);
            }
            Event::End(TagEnd::CodeBlock | TagEnd::HtmlBlock | TagEnd::MetadataBlock(_)) => self.in_block = false,
            _ if self.in_block => {}
            Event::Start(Tag::Table(columns)) => self.table(&columns, range),
            Event::Start(Tag::FootnoteDefinition(_)) => self.footnote(range),
            Event::Start(tag) => self.open(&tag, range),
            Event::End(TagEnd::Strong | TagEnd::Emphasis | TagEnd::Strikethrough | TagEnd::Link) => self.close(),
            other => self.word(&other, range),
        }
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parts(text: &str) -> Vec<(&str, Kind)> {
        Note::of(text, true).parts.into_iter().map(|part| (&text[part.range], part.kind)).collect()
    }

    #[test]
    fn an_open_code_block_does_not_swallow_the_rest() {
        assert_eq!(parts("```rust\n# Title"), [("# Title", Kind::Heading { level: 1 })]);
        let closed = parts("```rust\n# Title\n```\n# Next");
        assert_eq!(closed[0].0, "```rust\n# Title\n```");
        assert_eq!(closed[1], ("# Next", Kind::Heading { level: 1 }));
    }

    #[test]
    fn nothing_is_markdown_inside_of_code_and_properties() {
        let found = parts("---\ntags: \"#a\"\n---\n\n    # ==no==\n\n~~~\n- #tag\n~~~\n");
        assert_eq!(found.len(), 3, "{found:?}");
        assert_eq!(found[0], ("---\ntags: \"#a\"\n---", Kind::Properties));
    }

    #[test]
    fn positions_know_what_they_are_in() {
        let text = "#a [b](c.md \"t\") `d`\n```\nx\ny\n```";
        let note = Note::of(text, true);
        assert_eq!((note.link_at(5), note.link_at(1)), (Some("c.md"), None));
        assert_eq!(note.tag_at(1), Some(0..2));
        assert!(note.is_code(19) && !note.is_code(5));
        assert_eq!(note.code_at(21).map(|range| &text[range]), Some("x\ny"));
    }

    #[test]
    fn quotes_with_a_kind_are_boxes() {
        let found = parts("> [!tip] Look\n> **here**\n\n> quote");
        assert_eq!(found[0].1, Kind::Callout);
        assert_eq!(found[0].0, "> [!tip] Look\n> **here**");
        assert!(found.contains(&("> quote", Kind::Quote)));
    }

    #[test]
    fn lines_are_found_with_umlauts_around() {
        let note = Note::of("ü\n# ä\n", true);
        assert_eq!((note.lines.as_slice(), note.line_at(3), note.line_at(2)), ([0, 3, 8].as_slice(), 1, 0));
    }
}
