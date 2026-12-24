//! How much room words need, as the browser lays them out.

use crate::{browser::caret_at, pdf::viewer::Viewer};
use leptos::prelude::*;
use model::pdf::{TEXT_BOX_INSET, TextBoxStyle};

impl Viewer {
    /// The height of a box that is `width` wide and has room for all of its words, in points.
    pub(super) fn needed_height(self, style: &TextBoxStyle, text: &str, width: f64) -> f64 {
        let ends = 2.0 * TEXT_BOX_INSET.1;
        let css = format!("{} width: {width}px; visibility: hidden;", self.text_css(style, 1.0));
        let Some(body) = document().body() else { return 0.0 };
        let Some(copy) = lay_out(&body, text, &css) else { return 0.0 };
        let height = copy.get_bounding_client_rect().height();
        copy.remove();
        (height - ends).ceil() + ends
    }
}

/// The number of the letter at a point of the window, for a text that looks like `css` inside `parent`.
pub(super) fn letter_at(parent: &web_sys::Element, text: &str, css: &str, (x, y): (f64, f64)) -> Option<usize> {
    let copy = lay_out(parent, text, css)?;
    let found = caret_at(x, y);
    copy.remove();
    found.map(|at| at as usize)
}

/// Puts a text into the page, in the way that a field for it would show it.
fn lay_out(parent: &web_sys::Element, text: &str, css: &str) -> Option<web_sys::Element> {
    let copy = document().create_element("div").ok()?;
    copy.set_class_name("text-box-copy");
    copy.set_attribute("style", css).ok()?;
    // An empty last line would not count without something in it.
    copy.set_text_content(Some(&if text.is_empty() || text.ends_with('\n') {
        format!("{text}\u{200b}")
    } else {
        text.to_owned()
    }));
    parent.append_child(&copy).ok()?;
    Some(copy)
}
