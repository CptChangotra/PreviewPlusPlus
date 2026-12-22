//! Pictures and PDF pages shown inside a note.

use super::Renderer;
use crate::resolver::{is_external, page_of, split_anchor};
use model::document::DocumentKind;

impl Renderer<'_> {
    /// `source` is the whole `![[slides.pdf#page=2|300]]` or `![text|300](picture.png)`.
    pub(super) fn embed(&mut self, target: &str, wiki: bool, source: &str) {
        let (description, width) = description(source, wiki);
        let description = highlight::to_html(&description, &[]);
        let width = width.map(|width| format!(" width=\"{width}\"")).unwrap_or_default();
        let picture = |url: &str| {
            let url = highlight::to_html(url, &[]);
            format!("<img src=\"{url}\" alt=\"{description}\"{width} loading=\"lazy\">")
        };

        if is_external(target) {
            let html = if self.resolver.allows_remote_images() {
                picture(target)
            } else {
                format!("<span class=\"blocked\">Picture from the internet not loaded: {description}</span>")
            };
            return self.raw(html);
        }
        let (name, anchor) = split_anchor(target, wiki);
        let Some(path) = self.resolver.resolve(&name, wiki) else {
            let name = highlight::to_html(&name, &[]);
            return self.raw(format!("<span class=\"blocked\">File not found: {name}</span>"));
        };
        let attribute = highlight::to_html(&path, &[]);
        let html = match DocumentKind::detect(&path) {
            Some(DocumentKind::Image) => picture(&self.resolver.file_url(&path)),
            Some(DocumentKind::Pdf) => {
                let page = page_of(anchor.as_deref());
                let image = picture(&self.resolver.pdf_page_url(&path, page));
                format!(
                    "<a class=\"document embed\" href=\"#\" data-path=\"{attribute}\" data-anchor=\"page={}\">{image}</a>",
                    page + 1
                )
            }
            _ => format!("<a class=\"document\" href=\"#\" data-path=\"{attribute}\">{attribute}</a>"),
        };
        self.raw(html);
    }
}

/// The part after `|` is a width if it is a number and a description otherwise.
fn description(source: &str, wiki: bool) -> (String, Option<u32>) {
    let inner = if wiki {
        source.trim_start_matches("![[").trim_end_matches("]]")
    } else {
        source.trim_start_matches("![").split("](").next().unwrap_or_default()
    };
    match inner.rsplit_once('|') {
        Some((before, after)) => match after.trim().parse() {
            Ok(width) => (before.trim().to_owned(), Some(width).filter(|width| (1..=10_000).contains(width))),
            Err(_) => (after.trim().to_owned(), None),
        },
        None => (inner.to_owned(), None),
    }
}
