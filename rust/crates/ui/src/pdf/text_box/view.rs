//! A text box as it is on the page. The server draws the same into the picture of the page.

use crate::pdf::viewer::Viewer;
use leptos::prelude::*;
use model::pdf::{Rect, Rgba, TEXT_BOX_INSET, TextBoxStyle};

/// Where something is on a page that is `scale` times as large as on paper.
pub fn position(rect: Rect, scale: f64) -> String {
    let [x, y, width, height] = [rect.x, rect.y, rect.width, rect.height].map(|part| part * scale);
    format!("left: {x:.3}px; top: {y:.3}px; width: {width:.3}px; height: {height:.3}px;")
}

impl Viewer {
    /// A colour as this page shows it.
    pub fn shown(self, color: Rgba) -> String {
        if self.has_dark_pages() { color.on_dark_page().css() } else { color.css() }
    }

    /// The styles that write like a text box does.
    pub(super) fn text_css(self, style: &TextBoxStyle, scale: f64) -> String {
        let (sides, ends) = TEXT_BOX_INSET;
        format!(
            "{} font-size: {:.3}px; text-align: {}; color: {}; padding: {:.3}px {:.3}px;",
            self.app.fonts.css(&style.font),
            style.size * scale,
            style.align.css(),
            self.shown(style.color),
            ends * scale,
            sides * scale,
        )
    }
}

#[component]
pub fn BoxView(rect: Rect, text: String, style: TextBoxStyle, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let TextBoxStyle { fill, border, border_color, .. } = style;
    let dash = style.dash().map(|(dash, gap)| format!("{dash} {gap}"));
    let frame = rect.expanded(-border / 2.0);
    // The frame lies inside of the box, half its width away from the edge.
    let edge = (border > 0.0).then(|| {
        view! {
            <rect
                x=border / 2.0
                y=border / 2.0
                width=frame.width.max(0.0)
                height=frame.height.max(0.0)
                fill="none"
                stroke=move || viewer.shown(border_color)
                stroke-width=border
                stroke-dasharray=dash
            />
        }
    });
    let css = move || format!("{}{}", position(rect, scale.get()), viewer.text_css(&style, scale.get()));
    view! {
        <div class="text-box" style=css>
            <svg viewBox=format!("0 0 {} {}", rect.width, rect.height) preserveAspectRatio="none">
                {fill.map(|fill| view! { <rect width="100%" height="100%" fill=move || viewer.shown(fill) /> })}
                {edge}
            </svg>
            <span>{text}</span>
        </div>
    }
}
