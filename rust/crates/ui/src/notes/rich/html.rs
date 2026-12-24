//! Formatted words on the clipboard are web pages. That is how other programs hand them over.

use rtf::{Color, Runs, Shift, Style};
use std::sync::Arc;
use wasm_bindgen::JsCast;
use web_sys::{Element, HtmlElement, Node};

/// Elements that stand in lines of their own.
const BLOCKS: [&str; 18] = [
    "address",
    "article",
    "blockquote",
    "div",
    "dl",
    "figure",
    "footer",
    "form",
    "h1",
    "h2",
    "h3",
    "h4",
    "h5",
    "h6",
    "header",
    "li",
    "p",
    "tr",
];

pub fn to_html(text: &str, look: &Runs, font: impl Fn(&Style) -> String) -> String {
    let page = super::draw::page(text, look, &[], false, font);
    page.rows
        .into_iter()
        .map(|row| row.html.replacen("<div class=\"line\"", "<p", 1).replace("</div>", "</p>"))
        .collect()
}

/// `usual` is how words look that say nothing about it.
pub fn from_html(html: &str, usual: &Arc<Style>) -> Option<(String, Runs)> {
    // Nothing in a template is loaded or run.
    let template = leptos::prelude::document().create_element("template").ok()?;
    template.set_inner_html(html);
    let page = js_sys::Reflect::get(&template, &"content".into()).ok()?.dyn_into::<Node>().ok()?;
    let mut writer = Writer { text: String::new(), look: Runs::default(), is_source: false };
    writer.inside(&page, usual);
    let end = writer.text.trim_end_matches('\n').len();
    let start = end.min(writer.text.len() - writer.text.trim_start_matches('\n').len());
    (start < end).then(|| (writer.text[start..end].to_owned(), writer.look.slice(start..end)))
}

struct Writer {
    text: String,
    look: Runs,
    /// Whether spaces and line breaks are meant as they are.
    is_source: bool,
}

impl Writer {
    fn write(&mut self, words: &str, style: &Arc<Style>) {
        self.text.push_str(words);
        self.look.push(words.len(), style.clone());
    }

    fn inside(&mut self, parent: &Node, style: &Arc<Style>) {
        let mut next = parent.first_child();
        while let Some(node) = next {
            next = node.next_sibling();
            match node.node_type() {
                Node::TEXT_NODE => self.words(&node.text_content().unwrap_or_default(), style),
                Node::ELEMENT_NODE => {
                    if let Some(element) = node.dyn_ref::<Element>() {
                        self.element(element, style);
                    }
                }
                _ => {}
            }
        }
    }

    fn words(&mut self, words: &str, style: &Arc<Style>) {
        if self.is_source {
            return self.write(words, style);
        }
        for letter in words.chars() {
            if !matches!(letter, ' ' | '\n' | '\t' | '\r') {
                self.write(letter.encode_utf8(&mut [0; 4]), style);
            } else if !self.text.is_empty() && !self.text.ends_with([' ', '\n', '\t']) {
                self.write(" ", style);
            }
        }
    }

    fn element(&mut self, element: &Element, style: &Arc<Style>) {
        let name = element.local_name();
        match name.as_str() {
            "br" => return self.write("\n", style),
            "style" | "script" | "title" | "meta" | "head" | "template" => return,
            "td" | "th" if element.previous_element_sibling().is_some() => self.write("\t", style),
            _ => {}
        }
        let own = Arc::new(styled(element, &name, style));
        let is_block = BLOCKS.contains(&name.as_str()) || name == "pre";
        self.end_line(is_block, style);
        if name == "li" {
            self.write("•\t", &own);
        }
        let was_source = self.is_source;
        let white_space = declared(element, "white-space");
        self.is_source |= name == "pre" || white_space.starts_with("pre");
        self.inside(element, &own);
        self.is_source = was_source;
        self.end_line(is_block, style);
    }

    fn end_line(&mut self, is_block: bool, style: &Arc<Style>) {
        if is_block && !self.text.is_empty() && !self.text.ends_with('\n') {
            self.write("\n", style);
        }
    }
}

fn declared(element: &Element, property: &str) -> String {
    let style = element.dyn_ref::<HtmlElement>().map(HtmlElement::style);
    style.and_then(|style| style.get_property_value(property).ok()).unwrap_or_default()
}

fn styled(element: &Element, name: &str, around: &Style) -> Style {
    let mut style = around.clone();
    match name {
        "b" | "strong" | "th" => style.bold = true,
        "i" | "em" | "cite" => style.italic = true,
        "u" | "ins" => style.underline = true,
        "s" | "strike" | "del" => style.strike = true,
        "sup" => style.shift = Shift::Superscript,
        "sub" => style.shift = Shift::Subscript,
        "a" => {
            let link =
                element.get_attribute("href").filter(|link| link.contains(':') && !link.starts_with("javascript"));
            style.link = link.map(Into::into);
        }
        "h1" | "h2" | "h3" => {
            style.bold = true;
            style.size = match name {
                "h1" => 48,
                "h2" => 36,
                _ => 28,
            };
        }
        _ => {}
    }
    match declared(element, "font-weight").as_str() {
        "" => {}
        weight => style.bold = weight == "bold" || weight.parse().is_ok_and(|weight: f64| weight >= 600.0),
    }
    match declared(element, "font-style").as_str() {
        "" => {}
        slant => style.italic = slant == "italic" || slant.starts_with("oblique"),
    }
    let lines = declared(element, "text-decoration") + &declared(element, "text-decoration-line");
    style.underline |= lines.contains("underline");
    style.strike |= lines.contains("line-through");
    if let Some(size) = half_points(&declared(element, "font-size")) {
        style.size = size;
    }
    let family = declared(element, "font-family");
    let family = family.split(',').next().unwrap_or_default().trim().trim_matches(['"', '\'']);
    if !family.is_empty() && !family.starts_with(['-', '.']) && !family.contains("system-ui") {
        style.font = family.into();
    }
    // What is black everywhere else is also meant to be white on a dark page.
    if let Some(color) = color(&declared(element, "color")) {
        style.color = Some(color).filter(|color| *color != Color(0, 0, 0));
    }
    if let Some(color) = color(&declared(element, "background-color")) {
        style.background = Some(color).filter(|color| *color != Color(255, 255, 255));
    }
    style
}

/// A point is as large as a pixel in this app.
fn half_points(size: &str) -> Option<u16> {
    let (number, factor) = match (size.strip_suffix("px"), size.strip_suffix("pt")) {
        (Some(pixels), _) => (pixels, 1.5),
        (_, Some(points)) => (points, 2.0),
        _ => return None,
    };
    let half_points = number.parse::<f64>().ok()? * factor;
    (2.0..=3276.0).contains(&half_points).then_some(half_points.round() as u16)
}

/// Browsers write every colour that they read as `rgb(…)`.
fn color(css: &str) -> Option<Color> {
    let inside = css.strip_prefix("rgb")?.trim_start_matches('a').trim_start_matches('(').trim_end_matches(')');
    let parts: Vec<f64> = inside.split([',', ' ', '/']).filter_map(|part| part.parse().ok()).collect();
    match parts[..] {
        [_, _, _, 0.0] => None,
        [red, green, blue, ..] => Some(Color(red as u8, green as u8, blue as u8)),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sizes_and_colours_are_read() {
        assert_eq!((half_points("16px"), half_points("12pt"), half_points("1em")), (Some(24), Some(24), None));
        assert_eq!(color("rgb(255, 0, 10)"), Some(Color(255, 0, 10)));
        assert_eq!((color("rgba(1, 2, 3, 0)"), color("")), (None, None));
    }
}
