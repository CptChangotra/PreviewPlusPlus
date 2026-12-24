//! Notes to HTML.

mod callout;
mod embed;
mod inline;
mod sanitize;

use crate::{
    resolver::{Resolver, is_external, link_target},
    syntax::{Lines, options},
};
use callout::Callout;
use highlight::code;
use model::markdown::{RenderedLink, RenderedNote};
use pulldown_cmark::{CodeBlockKind, CowStr, Event, LinkType, Parser, Tag, TagEnd, TextMergeWithOffset, html};
use std::ops::Range;

/// What the reader decides about all notes.
#[derive(Clone, Copy, Debug)]
pub struct RenderStyle {
    /// Whether pictures may be loaded from the internet.
    pub remote_images: bool,
    /// Whether a single line break in the text is no line break on the page.
    pub strict_breaks: bool,
    /// Whether HTML in a note is part of the page. Otherwise it is shown as text.
    pub html: bool,
    /// Whether only the note itself can be read. Pictures then are nothing but their names.
    pub is_alone: bool,
}

impl Default for RenderStyle {
    fn default() -> Self {
        Self { remote_images: false, strict_breaks: false, html: true, is_alone: false }
    }
}

/// Renders `text`, the content of the note at `path`.
pub fn render(text: &str, path: &str, resolver: &dyn Resolver, style: RenderStyle) -> RenderedNote {
    let headings = crate::outline(text).headings;
    let marked: Vec<Range<usize>> =
        if text.contains("==") { live::Note::of(text, true).marked().collect() } else { Vec::new() };
    let mut renderer = Renderer {
        text,
        marked,
        path,
        resolver,
        style,
        lines: Lines::of(text),
        slugs: headings.iter().map(|heading| heading.slug.clone()).collect::<Vec<_>>().into_iter(),
        events: Vec::new(),
        block: None,
        in_embed: 0,
        quotes: Vec::new(),
        in_title: false,
        in_link: false,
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
    /// The `==marked words==`, with their signs.
    marked: Vec<Range<usize>>,
    path: &'a str,
    resolver: &'a dyn Resolver,
    style: RenderStyle,
    lines: Lines,
    slugs: std::vec::IntoIter<String>,
    events: Vec<Event<'a>>,
    /// The language and text of the code block being read.
    block: Option<(String, String)>,
    /// Inside a picture or an embedded document, whose own text is its description.
    in_embed: usize,
    /// The quotes around the current event, and which of them are callouts.
    quotes: Vec<Option<Callout>>,
    /// Whether the title of the innermost callout is being read.
    in_title: bool,
    in_link: bool,
    note: RenderedNote,
}

impl<'a> Renderer<'a> {
    fn event(&mut self, event: Event<'a>, range: Range<usize>) {
        if let (true, Event::Text(words) | Event::Code(words)) = (self.in_link, &event)
            && let Some(link) = self.note.links.last_mut()
        {
            link.label.push_str(words);
        }
        match event {
            Event::Start(Tag::MetadataBlock(_)) => {
                self.block = Some((String::new(), String::new()));
                self.properties(self.text[range].trim_end());
            }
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
            Event::Start(Tag::BlockQuote(_)) => self.open_quote(&self.text[range]),
            Event::End(TagEnd::BlockQuote(_)) => self.close_quote(),
            // A title is not a paragraph.
            Event::Start(Tag::Paragraph) if self.in_title => {}
            Event::End(TagEnd::Paragraph) if self.in_title => self.close_title(),
            Event::SoftBreak | Event::HardBreak if self.in_title => {
                self.close_title();
                self.events.push(Event::Start(Tag::Paragraph));
            }
            Event::Start(Tag::HtmlBlock) if !self.style.html => self.events.push(Event::Start(Tag::Paragraph)),
            Event::End(TagEnd::HtmlBlock) if !self.style.html => self.events.push(Event::End(TagEnd::Paragraph)),
            Event::Html(html) | Event::InlineHtml(html) if !self.style.html => self.events.push(Event::Text(html)),
            // As in the macOS app.
            Event::SoftBreak if !self.style.strict_breaks => self.events.push(Event::HardBreak),
            Event::Start(Tag::Heading { level, classes, attrs, .. }) => {
                let id = self.slugs.next().map(CowStr::from);
                self.events.push(Event::Start(Tag::Heading { level, id, classes, attrs }));
            }
            Event::Start(Tag::Link { link_type, dest_url, .. }) => {
                self.open_link(&dest_url, matches!(link_type, LinkType::WikiLink { .. }));
            }
            Event::End(TagEnd::Link) => {
                self.in_link = false;
                self.raw("</a>");
            }
            Event::InlineMath(source) => self.math("math-inline", &source),
            Event::DisplayMath(source) => self.math("math-display", &source),
            Event::TaskListMarker(done) => {
                let checked = if done { " checked" } else { "" };
                let line = self.lines.at(range.start);
                self.raw(format!("<input type=\"checkbox\" data-line=\"{line}\"{checked}>"));
            }
            Event::Text(words) => {
                if words[..] == self.text[range.clone()] {
                    self.marked_words(words, range.start);
                } else {
                    self.words(words, range.start);
                }
            }
            other => self.events.push(other),
        }
    }

    fn words(&mut self, words: CowStr<'a>, start: usize) {
        let before = self.text[..start].chars().next_back();
        let words = self.without_marker(words);
        self.events.extend(inline::with_tags(words, before.is_none_or(char::is_whitespace)));
    }

    /// The marked part may go on behind these words, if some of it is bold for example.
    fn marked_words(&mut self, words: CowStr<'a>, start: usize) {
        let range = start..start + words.len();
        let signs = |marked: &Range<usize>| [(marked.start, "<mark>"), (marked.end - 2, "</mark>")];
        let mut signs: Vec<_> = self.marked.iter().flat_map(signs).filter(|(at, _)| range.contains(at)).collect();
        signs.sort_unstable();
        let mut position = start;
        for (at, tag) in signs {
            self.words(self.text[position..at].into(), position);
            self.raw(tag);
            position = at + 2;
        }
        if position == start {
            self.words(words, start)
        } else {
            self.words(self.text[position..range.end].into(), position)
        }
    }

    /// The table above the note. What it cannot show stays as it was written.
    fn properties(&mut self, source: &str) {
        self.raw(match live::properties::read(source) {
            Some(rows) => live::properties::html(&rows),
            None => format!("<pre>{}</pre>", highlight::escaped(source)),
        });
    }

    fn raw(&mut self, html: impl Into<String>) {
        self.events.push(Event::InlineHtml(html.into().into()));
    }

    fn open_quote(&mut self, source: &str) {
        let callout = Callout::of(source);
        match &callout {
            None => self.events.push(Event::Start(Tag::BlockQuote(None))),
            Some(callout) => {
                self.raw(callout.opening());
                self.in_title = true;
            }
        }
        self.quotes.push(callout);
    }

    fn close_title(&mut self) {
        self.in_title = false;
        if let Some(Some(callout)) = self.quotes.last() {
            let (name, after) = (callout.name.clone(), callout.after_title());
            self.events.extend(name.map(|name| Event::Text(name.into())));
            self.raw(after);
        }
    }

    fn close_quote(&mut self) {
        match self.quotes.pop().flatten() {
            None => self.events.push(Event::End(TagEnd::BlockQuote(None))),
            Some(callout) => self.raw(callout.closing()),
        }
    }

    /// Takes `[!tip]` off the first words of a callout.
    fn without_marker(&self, words: CowStr<'a>) -> CowStr<'a> {
        let Some(Some(callout)) = self.quotes.last().filter(|_| self.in_title) else { return words };
        match words.strip_prefix(callout.marker.trim_end()) {
            Some(rest) => rest.trim_start().to_owned().into(),
            None => words,
        }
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
                let label = highlight::to_html(language, &[]);
                let body = highlight::to_html(source, &spans);
                self.raw(format!("<pre class=\"code\" data-language=\"{label}\"><code>{body}</code></pre>"));
            }
        }
    }

    fn open_link(&mut self, target: &str, wiki: bool) {
        self.in_link = true;
        if is_external(target) {
            self.note.links.push(RenderedLink { target: target.to_owned(), is_external: true, ..Default::default() });
            let href = highlight::to_html(target, &[]);
            self.raw(format!("<a class=\"external\" target=\"_blank\" href=\"{href}\">"));
            return;
        }
        let link = link_target(self.resolver, target, wiki, self.path);
        self.note.links.push(RenderedLink {
            target: target.to_owned(),
            path: link.path.clone(),
            anchor: link.anchor.clone(),
            ..Default::default()
        });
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
