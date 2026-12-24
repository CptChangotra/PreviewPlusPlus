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
                    {InkColor::TOOLS.map(|color| view! {
                        <button
                            type="button"
                            class="color-dot"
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
                    <IconButton glyph=Glyph::Strike label="Strikethrough" press=move |_| mark(MarkupStyle::Strikethrough) />
                </Show>
                <IconButton glyph=Glyph::Copy label="Copy (Ctrl+C)" press=move |_| viewer.copy_selection() />
                <IconButton glyph=Glyph::Link label="Copy with Source (Alt+Shift+C)" press=move |_| viewer.copy_with_source() />
                <Show when=move || app.settings.with(|settings| settings.ask_enabled)>
                    <IconButton glyph=Glyph::AskBubble label="Ask" press=move |_| viewer.app.ask_chosen() />
                </Show>
            </div>
        </Show>
    }
}

#[component]
pub fn AnnotationBar(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let annotation = Memo::new(move |_| {
        let is_idle = viewer.drafts.with(Vec::is_empty) && viewer.editing.with(Option::is_none);
        // Text boxes have their panel, notes and pictures their menus.
        let has_bar = |shape: &AnnotationShape| {
            !matches!(
                shape,
                AnnotationShape::TextBox { .. } | AnnotationShape::Note { .. } | AnnotationShape::Picture { .. }
            )
        };
        viewer.selected_annotation().filter(|annotation| {
            annotation.page == index && is_idle && has_bar(&annotation.shape) && !viewer.document.is_read_only()
        })
    });
    let has = move |test: fn(&AnnotationShape) -> bool| annotation.with(|a| a.as_ref().is_some_and(|a| test(&a.shape)));
    let has_color = move || !has(|shape| matches!(shape, AnnotationShape::Other { .. }));
    let words = move || {
        annotation.with(|a| a.as_ref().map(|a| a.shape.clone())).and_then(|shape| match shape {
            AnnotationShape::Other { text, .. } if !text.is_empty() => Some(text),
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
                            class="color-dot"
                            class:active=move || annotation.with(|a| a.as_ref().is_some_and(|a| a.color == color))
                            style:background=color.css()
                            title=color.label()
                            aria-label=color.label()
                            on:click=move |_| viewer.choose_color(color)
                        ></button>
                    }).collect_view()}
                </Show>
                <IconButton glyph=Glyph::Trash label="Delete (Del)" press=move |_| viewer.delete_selected() />
                {move || words().map(|words| view! { <p class="bar-text">{words}</p> })}
            </div>
        </Show>
    }
}
