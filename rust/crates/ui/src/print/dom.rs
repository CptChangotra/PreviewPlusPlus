//! Elements that are made by hand, because they go to the printer and not to the screen.

use super::cuts::Span;
use leptos::prelude::{document, window};
use wasm_bindgen::JsCast;
use web_sys::{Element, HtmlElement, Node};

pub fn make(tag: &str, class: &str) -> HtmlElement {
    let element = document().create_element(tag).expect("the names of tags are valid");
    element.set_class_name(class);
    element.unchecked_into()
}

pub fn style(element: &HtmlElement, name: &str, value: &str) {
    let _ = element.style().set_property(name, value);
}

/// A rule that wins against the style sheet.
pub fn force(element: &HtmlElement, name: &str, value: &str) {
    let _ = element.style().set_property_with_priority(name, value, "important");
}

pub fn all(root: &Element, selector: &str) -> Vec<HtmlElement> {
    let Ok(found) = root.query_selector_all(selector) else { return Vec::new() };
    (0..found.length()).filter_map(|index| found.get(index)?.dyn_into().ok()).collect()
}

pub fn child_nodes(node: &Node) -> Vec<Node> {
    let nodes = node.child_nodes();
    (0..nodes.length()).filter_map(|index| nodes.get(index)).collect()
}

/// Where something is in the window. Text can be in several places, one for each line.
pub fn places(node: &Node) -> Vec<Span> {
    let rects = match node.dyn_ref::<Element>() {
        Some(element) => vec![element.get_bounding_client_rect()],
        None => {
            let Ok(range) = document().create_range() else { return Vec::new() };
            let _ = range.select_node_contents(node);
            let Some(list) = range.get_client_rects() else { return Vec::new() };
            (0..list.length()).filter_map(|index| list.get(index)).collect()
        }
    };
    let seen = rects.into_iter().filter(|rect| rect.width() > 0.0 && rect.height() > 0.0);
    seen.map(|rect| Span { top: rect.top(), bottom: rect.bottom() }).collect()
}

pub fn computed(element: &Element, name: &str) -> String {
    let style = window().get_computed_style(element).ok().flatten();
    style.and_then(|style| style.get_property_value(name).ok()).unwrap_or_default()
}
