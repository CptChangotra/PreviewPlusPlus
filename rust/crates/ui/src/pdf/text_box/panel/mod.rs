//! The controls for the look of text boxes (Swift: TextBoxInspector.swift, TextBoxSettingsView.swift).
//!
//! The panel beside a page and the settings use the same ones. What they change is up to the `Format`.

mod border;
mod color_panel;
mod font;
mod format;
mod palette;
mod preset;
mod size;
mod stepper;

pub use format::{Change, Format};

use crate::{
    browser::closest,
    pdf::{tools::Tool, viewer::Viewer},
    widgets::{Glyph, Icon},
};
use border::BorderControls;
use font::FontPicker;
use leptos::{ev, prelude::*};
use model::pdf::TextAlign;
use palette::Palette;
use preset::Presets;
use size::SizeControls;
use std::sync::Arc;

/// Floats over the pages while there is a text box to format, or while one is about to be made.
#[component]
pub fn BoxPanel(viewer: Viewer) -> impl IntoView {
    let selected = Memo::new(move |_| viewer.selected_boxes().len());
    let is_writing = Memo::new(move |_| viewer.edited_box().is_some());
    let is_shown = move || is_writing.get() || selected.get() > 0 || viewer.tool.get() == Some(Tool::TextBox);
    let title = move || match (is_writing.get(), selected.get()) {
        (true, _) | (_, 1) => "Text Box".to_owned(),
        (_, 0) => "Next Text Box".to_owned(),
        (_, count) => format!("Text Boxes ({count})"),
    };
    // Whoever is writing can go on after a click in here.
    let keep_focus = |event: ev::MouseEvent| {
        if closest(event.target(), "input").is_none() {
            event.prevent_default();
        }
    };
    let format = viewer.box_format();
    view! {
        <Show when=is_shown>
            <aside class="box-panel" aria-label="Text Box Formatting Panel" on:mousedown=keep_focus>
                <header>
                    <h2>{title}</h2>
                    <Show when=move || is_writing.get()>
                        <button
                            type="button"
                            aria-label="Done Editing Text Box"
                            on:click=move |_| viewer.finish_editing(true)
                        >
                            "Done"
                        </button>
                    </Show>
                </header>
                <FormatControls format />
            </aside>
        </Show>
    }
}

#[component]
pub fn FormatControls(format: Format) -> impl IntoView {
    view! {
        <div class="box-format">
            <FontPicker format />
            <SizeControls format />
            <hr />
            <Presets format />
            <hr />
            <Palette format is_fill=false />
            <Alignment format />
            <hr />
            <Palette format is_fill=true />
            {move || format.notice.get().map(|notice| view! { <Notice notice format /> })}
            <hr />
            <BorderControls format />
        </div>
    }
}

#[component]
fn Alignment(format: Format) -> impl IntoView {
    let choice = move |align: TextAlign| {
        let glyph = match align {
            TextAlign::Center => Glyph::AlignCenter,
            TextAlign::Right => Glyph::AlignRight,
            TextAlign::Left | TextAlign::Justified => Glyph::AlignLeft,
        };
        let label = format!("Align {}", align.label());
        let is_active = move || format.common(|style| style.align) == Some(align);
        view! {
            <button
                type="button"
                class="format-button"
                class:active=is_active
                aria-pressed=move || is_active().to_string()
                aria-label=label.clone()
                title=label
                on:click=move |_| format.change(Arc::new(move |style| style.align = align))
            >
                <Icon glyph small=true />
            </button>
        }
    };
    view! {
        <div class="format-row">
            <span>"Alignment"</span>
            {TextAlign::CHOICES.map(choice).collect_view()}
        </div>
    }
}

#[component]
fn Notice(notice: &'static str, format: Format) -> impl IntoView {
    view! {
        <p class="format-notice" role="status">
            <Icon glyph=Glyph::Info small=true />
            <span>{notice}</span>
            <button
                type="button"
                aria-label="Dismiss color adjustment note"
                on:click=move |_| format.notice.set(None)
            >
                <Icon glyph=Glyph::Close small=true />
            </button>
        </p>
    }
}
