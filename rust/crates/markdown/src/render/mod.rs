//! Notes to HTML.

mod embed;
mod inline;
mod sanitize;

use crate::{
    resolver::{Resolver, is_external, link_target},
    syntax::{Lines, options},
};
use highlight::{Token, code};
use model::markdown::RenderedNote;
use pulldown_cmark::{CodeBlockKind, CowStr, Event, LinkType, Parser, Tag, TagEnd, TextMergeWithOffset, html};
use std::ops::Range;

/// Renders `text`, the content of the note at `path`.
pub fn render(text: &str, path: &str, resolver: &dyn Resolver) -> RenderedNote {
    let headings = crate::outline(text).headings;
    let mut renderer = Renderer {
        text,
        path,
        resolver,
        lines: Lines::of(text),
        slugs: headings.iter().map(|heading| heading.slug.clone()).collect::<Vec<_>>().into_iter(),
        events: Vec::new(),
        block: None,
        in_embed: 0,
        note: RenderedNote { headings, ..Default::default() },
    };
    for (event, range) in TextMergeWithOffset::new(Parser::new_ext(text, options()).into_offset_iter()) {
        renderer.event(event, range);
    }
    let mut raw = String::with_capacity(text.len() * 2);
    html::push_html(&mut raw, renderer.events.into_iter());
    RenderedNote { html: sanitize::clean(&raw), ..renderer.note }
}

struct Renderer<'a> {
    text: &'a str,
    path: &'a str,
    resolver: &'a dyn Resolver,
    lines: Lines,
    slugs: std::vec::IntoIter<String>,
    events: Vec<Event<'a>>,
    /// The language and text of the code block being read.
    block: Option<(String, String)>,
    /// Inside a picture or an embedded document, whose own text is its description.
    in_embed: usize,
    note: RenderedNote,
}

impl<'a> Renderer<'a> {
    fn event(&mut self, event: Event<'a>, range: Range<usize>) {
        match event {
            Event::Start(Tag::MetadataBlock(_)) => self.block = Some((String::new(), String::new())),
            Event::End(TagEnd::MetadataBlock(_)) => self.block = None,
            Event::Start(Tag::CodeBlock(kind)) => {
                let language = match &kind {
                    CodeBlockKind::Fenced(info) => info.split([' ', ',', '{']).next().unwrap_or_default().to_owned(),
                    CodeBlockKind::Indented => String::new(),
                };
                self.block = Some((language, String::new()));
            }
            Event::End(TagEnd::CodeBlock) => {
                if let Some((language, source)) = self.block.take() {
                    self.code_block(&language, &source);
                }
            }
            Event::Text(words) if self.block.is_some() => {
                if let Some((_, source)) = &mut self.block {
                    source.push_str(&words);
                }
            }
            Event::Start(Tag::Image { link_type, dest_url, .. }) => {
                self.in_embed += 1;
                if self.in_embed == 1 {
                    self.embed(&dest_url, matches!(link_type, LinkType::WikiLink { .. }), &self.text[range]);
                }
            }
            Event::End(TagEnd::Image) => self.in_embed -= 1,
            _ if self.in_embed > 0 => {}
            Event::Start(Tag::Heading { level, classes, attrs, .. }) => {
                let id = self.slugs.next().map(CowStr::from);
                self.events.push(Event::Start(Tag::Heading { level, id, classes, attrs }));
            }
            Event::Start(Tag::Link { link_type, dest_url, .. }) => {
                self.open_link(&dest_url, matches!(link_type, LinkType::WikiLink { .. }));
            }
            Event::End(TagEnd::Link) => self.raw("</a>"),
            Event::InlineMath(source) => self.math("math-inline", &source),
            Event::DisplayMath(source) => self.math("math-display", &source),
            Event::TaskListMarker(done) => {
                let checked = if done { " checked" } else { "" };
                let line = self.lines.at(range.start);
                self.raw(format!("<input type=\"checkbox\" data-line=\"{line}\"{checked}>"));
            }
            Event::Text(words) => {
                let after = self.text[..range.start].chars().next_back();
                self.events.extend(inline::with_tags(words, after.is_none_or(char::is_whitespace)));
            }
            other => self.events.push(other),
        }
    }

    fn raw(&mut self, html: impl Into<String>) {
        self.events.push(Event::InlineHtml(html.into().into()));
    }

    fn math(&mut self, class: &str, source: &str) {
        self.note.has_math = true;
        self.raw(format!("<span class=\"{class}\">{}</span>", highlight::to_html(source, &[])));
    }

    fn code_block(&mut self, language: &str, source: &str) {
        match language {
            "mermaid" => {
                self.note.has_diagrams = true;
                self.raw(format!("<pre class=\"diagram\">{}</pre>", highlight::to_html(source, &[])));
            }
            "math" | "latex-math" => self.math("math-display", source),
            _ => {
                let spans = code::spans(language, source);
                debug_assert!(spans.iter().all(|(_, token)| *token != Token::Marker));
                let label = highlight::to_html(language, &[]);
                let body = highlight::to_html(source, &spans);
                self.raw(format!("<pre class=\"code\" data-language=\"{label}\"><code>{body}</code></pre>"));
            }
        }
    }

    fn open_link(&mut self, target: &str, wiki: bool) {
        if is_external(target) {
            let href = highlight::to_html(target, &[]);
            self.raw(format!("<a class=\"external\" target=\"_blank\" href=\"{href}\">"));
            return;
        }
        let link = link_target(self.resolver, target, wiki, self.path);
        let attribute = |name: &str, value: Option<&str>| {
            value.map(|value| format!(" data-{name}=\"{}\"", highlight::to_html(value, &[]))).unwrap_or_default()
        };
        let anchor = attribute("anchor", link.anchor.as_deref());
        self.raw(match &link.path {
            Some(path) => format!("<a class=\"document\" href=\"#\"{}{anchor}>", attribute("path", Some(path))),
            // Following a link to a note that does not exist offers to create it.
            None => format!("<a class=\"missing\" href=\"#\"{}>", attribute("target", Some(target))),
        });
    }
}
