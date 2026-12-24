//! What follows the pointer: the colour of the tool, the size of the eraser, a picture that waits for
//! its place (Swift: InteractivePDFView+PointerPreview.swift).

use super::{tools::Tool, viewer::Viewer};
use crate::browser::png_address;
use leptos::prelude::*;
use model::pdf::{InkColor, MarkupStyle, Rgba};

/// From the tip of the pointer to the dot, in pixels.
const OFFSET: f64 = 14.0;

impl Viewer {
    /// The colour that the tool in hand leaves behind.
    pub fn tool_color(self) -> Option<Rgba> {
        Some(match self.tool.get()? {
            Tool::Markup(MarkupStyle::Underline | MarkupStyle::Strikethrough) => Rgba::BLACK,
            Tool::TextBox => self.next_box_style().color,
            Tool::Picture | Tool::Signature => InkColor::Blue.into(),
            _ => self.color.get().into(),
        })
    }
}

#[component]
pub fn Follower(viewer: Viewer) -> impl IntoView {
    let hover = viewer.hover;
    let pointer = Memo::new(move |_| hover.with(|hover| hover.pointer));
    let is_partial = Memo::new(move |_| hover.with(|hover| hover.is_partial));
    let at = move |by: f64| {
        let (x, y) = pointer.get().unwrap_or_default();
        format!("translate({:.1}px, {:.1}px)", x + by, y + by)
    };
    let dot = move || {
        let color = viewer.tool_color().filter(|_| viewer.tool.get() != Some(Tool::Eraser))?;
        Some(
            view! { <i class="pointer-dot" style:background=viewer.shown(color) style:transform=move || at(OFFSET)></i> },
        )
    };
    let ring = move || {
        let is_shown = viewer.tool.get() == Some(Tool::Eraser) && is_partial.get();
        let size = viewer.app.settings.with(|settings| settings.eraser_size).max(4.0);
        is_shown.then(|| {
            view! {
                <i
                    class="eraser-ring"
                    style=format!("width: {size}px; height: {size}px")
                    style:transform=move || at(-size / 2.0)
                ></i>
            }
        })
    };
    let picture = move || {
        let picture = viewer.picture.get()?;
        let (width, height) = picture.placed_size();
        let scale = viewer.layout.with(|layout| layout.scale);
        let (width, height) = (width * scale, height * scale);
        let place = move || {
            let (x, y) = pointer.get().unwrap_or_default();
            format!("translate({:.1}px, {:.1}px)", x - width / 2.0, y - height / 2.0)
        };
        Some(view! {
            <img
                class="pointer-picture"
                class:signature=picture.signature.is_some()
                class:dark=viewer.has_dark_pages()
                alt=""
                src=png_address(&picture.png)
                style=format!("width: {width}px; height: {height}px")
                style:transform=place
            />
        })
    };
    view! {
        <Show when=move || pointer.get().is_some()>
            <div class="followers" aria-hidden="true">{picture} {ring} {dot}</div>
        </Show>
    }
}
