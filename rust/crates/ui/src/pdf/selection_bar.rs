//! Small bars that appear next to selected text and selected annotations.

use super::viewer::Viewer;
use crate::{
    state::use_app,
    widgets::{Glyph, IconButton},
};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, InkColor, MarkupStyle, Rect};

/// `width` is about how wide the bar is. It keeps the bar on the page.
fn above(bounds: Rect, scale: f64, width: u32) -> String {
    let (x, y) = (bounds.x * scale, (bounds.y * scale - 46.0).max(4.0));
    format!("left: max(0px, min({x}px, 100% - {width}px)); top: {y}px")
}

#[component]
pub fn SelectionBar(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let app = use_app();
    // Appears where the selection starts.
    let place = Memo::new(move |_| {
        let is_browsing = viewer.tool.with(Option::is_none);
        let first = viewer.selected_text().into_iter().next().filter(|page| page.page == index && is_browsing)?;
        first.lines.first().copied()
    });
    let can_mark = move || !viewer.document.is_read_only();
    let mark = move |style: MarkupStyle| viewer.mark_selection(style, viewer.color.get_untracked());
    view! {
        <Show when=move || place.get().is_some()>
            <div class="floating bar" style=move || place.get().map(|bounds| above(bounds, scale.get(), 330))>
                <Show when=can_mark>
                    {InkColor::ALL.map(|color| view! {
                        <button
                            type="button"
                            class="swatch"
                            style:background=color.css()
                            title=format!("Highlight in {}", color.label().to_lowercase())
                            aria-label=format!("Highlight in {}", color.label().to_lowercase())
                            on:click=move |_| {
                                viewer.color.set(color);
                                viewer.mark_selection(MarkupStyle::Highlight, color);
                            }
                        ></button>
                    }).collect_view()}
                    <IconButton glyph=Glyph::Underline label="Underline" press=move |_| mark(MarkupStyle::Underline) />
                    <IconButton glyph=Glyph::Strike label="Strike through" press=move |_| mark(MarkupStyle::Strikethrough) />
                </Show>
                <IconButton glyph=Glyph::Copy label="Copy (Ctrl+C)" press=move |_| viewer.copy_selection() />
                <IconButton glyph=Glyph::Link label="Copy as a quote with a link to this page" press=move |_| viewer.copy_as_quote() />
                <Show when=move || app.settings.with(|settings| settings.ask_enabled)>
                    <IconButton glyph=Glyph::Question label="Copy as a question for a chat site" press=move |_| viewer.ask() />
                </Show>
            </div>
        </Show>
    }
}

#[component]
pub fn AnnotationBar(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let annotation = Memo::new(move |_| {
        let is_idle = viewer.draft.with(Option::is_none) && viewer.editing.with(Option::is_none);
        viewer
            .selected_annotation()
            .filter(|annotation| annotation.page == index && is_idle && !viewer.document.is_read_only())
    });
    let has = move |test: fn(&AnnotationShape) -> bool| annotation.with(|a| a.as_ref().is_some_and(|a| test(&a.shape)));
    let has_text = move || has(|shape| matches!(shape, AnnotationShape::Note { .. } | AnnotationShape::TextBox { .. }));
    let has_color =
        move || !has(|shape| matches!(shape, AnnotationShape::Picture { .. } | AnnotationShape::Other { .. }));
    let words = move || {
        annotation.with(|a| a.as_ref().map(|a| a.shape.clone())).and_then(|shape| match shape {
            AnnotationShape::Note { text, .. } | AnnotationShape::Other { text, .. } if !text.is_empty() => Some(text),
            _ => None,
        })
    };
    view! {
        <Show when=move || annotation.with(Option::is_some)>
            <div class="floating bar" style=move || annotation.with(|a| a.as_ref().map(|a| above(a.bounds, scale.get(), 200)))>
                <Show when=has_color>
                    {InkColor::ALL.map(|color| view! {
                        <button
                            type="button"
                            class="swatch"
                            class:active=move || annotation.with(|a| a.as_ref().is_some_and(|a| a.color == color))
                            style:background=color.css()
                            title=color.label()
                            aria-label=color.label()
                            on:click=move |_| viewer.choose_color(color)
                        ></button>
                    }).collect_view()}
                </Show>
                <Show when=has_text>
                    <IconButton glyph=Glyph::Text label="Edit text" press=move |_| viewer.edit_selected() />
                </Show>
                <IconButton glyph=Glyph::Trash label="Delete (Del)" press=move |_| viewer.delete_selected() />
                {move || words().map(|words| view! { <p class="bar-text">{words}</p> })}
            </div>
        </Show>
    }
}
