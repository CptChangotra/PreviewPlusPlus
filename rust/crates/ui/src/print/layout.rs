//! Puts a note on paper: first on one long sheet as wide as the text, which is then cut into pages
//! (Swift: `generatePDFData` in MarkdownPDFExporter.swift).
//!
//! One pixel of the sheet is one point on paper. The printer makes it larger (`95-print.css`).

use super::{
    cuts::{Sheet, Span},
    dom::{all, child_nodes, computed, force, make, places, style},
    footnotes::{add_footnotes, leads_out},
};
use crate::{api::Project, notes::typeset};
use futures_util::future::join_all;
use leptos::prelude::document;
use model::{
    app::ApiError,
    markdown::RenderRequest,
    print::{PrintOptions, PrintTheme, base_name, title_for},
};
use wasm_bindgen::JsCast;
use wasm_bindgen_futures::JsFuture;
use web_sys::{HtmlElement, HtmlImageElement, Node};

/// The note as it is in the editor.
#[derive(Clone)]
pub struct Source {
    pub project: Project,
    pub path: String,
    pub text: String,
    pub app_is_dark: bool,
}

impl Source {
    pub fn file_name(&self) -> &str {
        model::file::file_name(&self.path)
    }

    /// What the printed file is called.
    pub fn title(&self, options: &PrintOptions) -> String {
        let given = options.title.trim();
        if !given.is_empty() {
            return given.to_owned();
        }
        let title = title_for(&self.text, self.file_name(), options).text;
        if title.is_empty() { base_name(self.file_name()).to_owned() } else { title }
    }

    fn is_dark(&self, options: &PrintOptions) -> bool {
        options.theme == PrintTheme::MatchApp && self.app_is_dark
    }
}

/// The long sheet is on the page while it is measured, far outside of the window.
struct Desk(HtmlElement);

impl Drop for Desk {
    fn drop(&mut self) {
        self.0.remove();
    }
}

/// Tells how far it is through `step`: a share and what it does.
pub async fn lay_out(
    source: &Source,
    options: &PrintOptions,
    step: impl Fn(f64, &str),
) -> Result<Vec<HtmlElement>, ApiError> {
    step(0.1, "Preparing layout…");
    let title = title_for(&source.text, source.file_name(), options);
    let request = RenderRequest { path: source.path.clone(), text: title.body };
    let note = source.project.render(&request).await?;

    let (width, room) = options.printable();
    let desk = Desk(ink("print-desk", source, options));
    style(&desk.0, "width", &format!("{width}px"));
    let content = make("article", "note-page rendered print-content");
    let _ = desk.0.append_child(&content);
    if let Some(body) = document().body() {
        let _ = body.append_child(&desk.0);
    }

    step(0.35, "Rendering diagrams & math…");
    typeset(&content, &note.html, source.is_dark(options)).await;
    if !title.text.is_empty() {
        let (header, heading) = (make("header", "print-title"), make("h1", ""));
        heading.set_text_content(Some(&title.text));
        let _ = header.append_child(&heading);
        let _ = content.insert_before(&header, content.first_child().as_ref());
    }
    if options.footnotes {
        add_footnotes(&content);
    }
    finish_links(&content);
    load_pictures(&content).await;

    step(0.6, "Fitting content & finding page breaks…");
    fit_wide_parts(&content, options);
    let cuts = measure(&content).cut(room);
    let count = cuts.len();
    let paper = |(index, cut): (usize, Span)| {
        let labels = [
            options.header.then(|| source.title(options)),
            options.page_numbers.then(|| format!("{} / {count}", index + 1)),
        ];
        page(source, options, &content, cut, labels)
    };
    Ok(cuts.into_iter().enumerate().map(paper).collect())
}

/// An element with the colours and letters of the chosen theme.
fn ink(class: &str, source: &Source, options: &PrintOptions) -> HtmlElement {
    let theme = match options.theme {
        PrintTheme::Light => "light",
        PrintTheme::MatchApp => "match",
        PrintTheme::PrintFriendly => "friendly",
    };
    let wrap = if options.wrap_code { "wraps-code" } else { "" };
    let element = make("div", &format!("{class} print-ink {theme} {wrap}"));
    let _ = element.set_attribute("data-theme", if source.is_dark(options) { "dark" } else { "light" });
    style(&element, "--print-size", &format!("{}px", options.font_size.points()));
    style(&element, "--print-room", &format!("{}px", options.printable().1));
    element
}

/// Links into the workspace lead nowhere from a sheet of paper.
fn finish_links(content: &HtmlElement) {
    for link in all(content, "a[href]") {
        if !link.get_attribute("href").is_some_and(|address| leads_out(&address)) {
            let _ = link.remove_attribute("href");
        }
    }
}

async fn load_pictures(content: &HtmlElement) {
    let pictures = all(content, "img").into_iter().filter_map(|picture| picture.dyn_into::<HtmlImageElement>().ok());
    // Those that cannot be loaded are printed as what they are, missing.
    join_all(pictures.map(|picture| {
        let _ = picture.set_attribute("loading", "eager");
        JsFuture::from(picture.decode())
    }))
    .await;
    if let Ok(fonts) = document().fonts().ready() {
        let _ = JsFuture::from(fonts).await;
    }
}

/// Makes tables smaller, and code whose lines do not wrap, until they are not wider than the text.
fn fit_wide_parts(content: &HtmlElement, options: &PrintOptions) {
    let page_right = content.get_bounding_client_rect().right();
    let selector = if options.wrap_code { "table" } else { "table, pre" };
    for part in all(content, selector).into_iter().rev() {
        let Some(mut frame) = part.parent_element().and_then(|parent| parent.dyn_into::<HtmlElement>().ok()) else {
            continue;
        };
        let place = part.get_bounding_client_rect();
        let available = page_right.min(frame.get_bounding_client_rect().right()) - place.left();
        let inner = part.scroll_width() + part.offset_width() - part.client_width();
        let needed = place.width().max(inner.into());
        if available <= 0.0 || needed <= 0.0 {
            continue;
        }
        let is_table = part.tag_name().eq_ignore_ascii_case("table");
        let wanted =
            if is_table && !options.scale_tables { options.table_scale.clamp(50.0, 100.0) / 100.0 } else { 1.0 };
        let scale = wanted.min(available / needed);
        if scale >= 0.999 {
            continue;
        }
        if !frame.class_list().contains("code-block") {
            frame = make("div", "");
            style(&frame, "margin", &computed(&part, "margin"));
            let _ = part.before_with_node_1(&frame);
            let _ = frame.append_child(&part);
            force(&part, "margin", "0");
        }
        if !is_table {
            style(&part, "width", &format!("{needed}px"));
        }
        let height = part.get_bounding_client_rect().height();
        // It keeps its measures and only looks smaller, so its lines break where they did.
        style(&part, "transform-origin", "top left");
        style(&part, "transform", &format!("scale({scale})"));
        style(&frame, "height", &format!("{}px", height * scale));
        force(&frame, "overflow", "clip");
    }
}

fn measure(content: &HtmlElement) -> Sheet {
    let origin = content.get_bounding_client_rect();
    let here = |span: Span| Span { top: span.top - origin.top(), bottom: span.bottom - origin.top() };
    let spans = |selector: &str| all(content, selector).iter().flat_map(|part| places(part)).map(here).collect();
    let mut lines = Vec::new();
    collect_lines(content, &mut lines);
    // Not the height of the element: an empty space at the end needs no page of its own.
    let bottom = child_nodes(content).iter().flat_map(places).map(|span| here(span).bottom).fold(0.0, f64::max);
    Sheet {
        height: bottom.ceil().max(1.0),
        lines: lines.into_iter().map(here).collect(),
        pictures: [spans("img"), drawings(content).into_iter().map(here).collect()].concat(),
        blocks: spans("tr, pre, blockquote, figure, .callout, details, .math-display"),
        headings: spans("h1, h2, h3, h4, h5, h6"),
    }
}

/// Formulas and diagrams. They are not HTML elements.
fn drawings(content: &HtmlElement) -> Vec<Span> {
    let Ok(found) = content.query_selector_all("svg") else { return Vec::new() };
    (0..found.length()).filter_map(|index| found.get(index)).flat_map(|drawing| places(&drawing)).collect()
}

fn collect_lines(node: &Node, lines: &mut Vec<Span>) {
    for child in child_nodes(node) {
        if child.node_type() == Node::TEXT_NODE {
            if child.text_content().is_some_and(|text| !text.trim().is_empty()) {
                lines.extend(places(&child));
            }
        } else if !matches!(child.node_name().to_lowercase().as_str(), "svg" | "style" | "script") {
            collect_lines(&child, lines);
        }
    }
}

/// One sheet of paper with a part of the long one.
fn page(
    source: &Source,
    options: &PrintOptions,
    content: &HtmlElement,
    cut: Span,
    [header, number]: [Option<String>; 2],
) -> HtmlElement {
    let ((width, height), sides) = (options.sheet(), options.sides());
    let paper = ink("print-paper", source, options);
    style(&paper, "width", &format!("{width}px"));
    style(&paper, "height", &format!("{height}px"));

    let window = make("div", "print-window");
    style(&window, "left", &format!("{}px", sides.left));
    style(&window, "top", &format!("{}px", sides.top));
    style(&window, "width", &format!("{}px", options.printable().0));
    style(&window, "height", &format!("{}px", cut.bottom - cut.top));
    let _ = window.append_child(&part_of(content, cut));
    let _ = paper.append_child(&window);

    for (text, side, size) in [(header, "top", sides.top), (number, "bottom", sides.bottom)] {
        let Some(text) = text else { continue };
        let (label, words) = (make("div", "print-label"), make("span", ""));
        words.set_text_content(Some(&text));
        let _ = label.append_child(&words);
        style(&label, side, "0");
        style(&label, "height", &format!("{size}px"));
        style(&label, "left", &format!("{}px", sides.left));
        style(&label, "right", &format!("{}px", sides.right));
        let _ = paper.append_child(&label);
    }
    paper
}

/// A copy of what can be seen between two heights, moved so that the cut is at the top.
fn part_of(content: &HtmlElement, cut: Span) -> HtmlElement {
    let origin = content.get_bounding_client_rect().top();
    let nodes = child_nodes(content);
    let spans: Vec<Option<Span>> = nodes
        .iter()
        .map(|node| {
            places(node).into_iter().reduce(|a, b| Span { top: a.top.min(b.top), bottom: a.bottom.max(b.bottom) })
        })
        .map(|span| span.map(|span| Span { top: span.top - origin, bottom: span.bottom - origin }))
        .collect();
    let is_seen = |span: &Option<Span>| span.is_some_and(|span| span.bottom > cut.top && span.top < cut.bottom);
    let part = make("div", "note-page rendered print-content");
    let (Some(first), Some(last)) = (spans.iter().position(is_seen), spans.iter().rposition(is_seen)) else {
        return part;
    };
    let top = spans[first].map_or(0.0, |span| span.top);
    style(&part, "margin-top", &format!("{}px", top - cut.top));
    for (index, node) in nodes[first..=last].iter().enumerate() {
        let Ok(copy) = node.clone_node_with_deep(true) else { continue };
        if index == 0
            && let Some(element) = copy.dyn_ref::<HtmlElement>()
        {
            force(element, "margin-top", "0");
        }
        let _ = part.append_child(&copy);
    }
    part
}
