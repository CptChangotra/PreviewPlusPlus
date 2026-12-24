//! Parts that take whole lines and come from the Markdown parser.

use super::{Kind, Part, Reader};
use pulldown_cmark::{Alignment, CodeBlockKind, Event, Tag};
use std::ops::Range;

impl Reader<'_> {
    /// Code, HTML or properties. In quotes they are only words.
    pub(super) fn block(&mut self, event: &Event<'_>, range: Range<usize>) -> Option<usize> {
        let range = self.whole_lines(range);
        let source = &self.text[range.clone()];
        let kind = match event {
            Event::Start(Tag::CodeBlock(CodeBlockKind::Fenced(info))) => {
                if !is_closed(source) {
                    self.in_block = false;
                    return source.find('\n').map(|end| range.start + end + 1);
                }
                let language = info.split([' ', ',', '{']).next().unwrap_or_default().to_owned();
                Kind::Code { language, is_fenced: true }
            }
            Event::Start(Tag::CodeBlock(_)) => Kind::Code { language: String::new(), is_fenced: false },
            Event::Start(Tag::MetadataBlock(_)) => Kind::Properties,
            _ if source.trim_start().starts_with("<!--") => Kind::Comment,
            _ if self.with_html && self.lists == 0 => Kind::HtmlBlock,
            _ => Kind::Html,
        };
        if self.quotes == 0 {
            self.parts.push(Part::new(range, kind));
        }
        None
    }

    pub(super) fn table(&mut self, columns: &[Alignment], range: Range<usize>) {
        if self.quotes > 0 {
            return;
        }
        let align = |column: &Alignment| match column {
            Alignment::Center => "center",
            Alignment::Right => "right",
            Alignment::Left | Alignment::None => "",
        };
        let range = self.whole_lines(range);
        let source = &self.text[range.clone()];
        let head = source.len() - source.trim_start().trim_start_matches('|').trim_start().len();
        let kind = Kind::Table { columns: columns.iter().map(align).collect(), head: range.start + head };
        self.parts.push(Part::new(range, kind));
    }

    /// From the start of the first line, without the last line break.
    fn whole_lines(&self, range: Range<usize>) -> Range<usize> {
        let start = self.text[..range.start].rfind('\n').map_or(0, |index| index + 1);
        let source = &self.text[start..range.end];
        start..start + source.trim_end_matches(['\n', '\r']).len()
    }
}

/// Whether a fenced block has its last line.
fn is_closed(source: &str) -> bool {
    let first = source.trim_start();
    let Some(sign) = first.chars().next() else { return false };
    let length = first.len() - first.trim_start_matches(sign).len();
    let Some((_, last)) = source.rsplit_once('\n') else { return false };
    let last = last.trim();
    last.len() >= length && last.chars().all(|char| char == sign)
}
