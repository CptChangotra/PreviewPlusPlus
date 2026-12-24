//! The window of a document that floats: the document alone, with its controls only while the
//! pointer is over it (Swift: PictureInPictureView.swift).

use super::panes::Document;
use crate::{
    book::theme_name,
    browser::{self, Debounce},
    commands::Command,
    state::use_app,
    widgets::{Glyph, Icon},
};
use leptos::{ev, prelude::*};
use model::document::DocumentKind;
use uuid::Uuid;

/// The window has no frame, so the page says where it can be made larger.
const EDGES: [&str; 8] = ["n", "e", "s", "w", "ne", "se", "sw", "nw"];

#[component]
pub fn FloatingWindow() -> impl IntoView {
    let app = use_app();
    let shown = Memo::new(move |_| {
        app.session
            .with(|session| session.focused().map(|pane| (pane.id, pane.kind)).filter(|_| app.project().is_some()))
    });
    // Text starts below the controls. Pages and pictures use the whole window, and books leave room by themselves.
    let is_whole =
        move || matches!(shown.get(), Some((_, DocumentKind::Pdf | DocumentKind::Image | DocumentKind::Epub)));
    let title = move || app.session.with(|session| session.focused().map(|pane| pane.title().to_owned()));
    let pause = Debounce::new(400);
    Effect::new(move |known: Option<(f64, f64)>| {
        let size = app.window_size.get();
        if known.is_some_and(|known| known != size) {
            pause.run(move || app.keep_floating_size(size.0, size.1));
        }
        size
    });
    view! {
        <div
            class="lifted"
            class:whole=is_whole
            class:framed=move || !app.is_desktop()
            aria-label=move || format!("Picture in Picture, {}", title().unwrap_or_default())
        >
            {move || shown.get().map(|(pane, _): (Uuid, _)| view! {
                <section class="pane"><Document pane /></section>
            })}
            <Controls title=Signal::derive(move || title().unwrap_or_default()) />
            {move || app.is_desktop().then(|| EDGES.map(|edge| view! {
                <div class=format!("lifted-edge {edge}") on:pointerdown=move |event| ask_window(&event, &format!("resize {edge}"))></div>
            }))}
        </div>
    }
}

#[component]
fn Controls(#[prop(into)] title: Signal<String>) -> impl IntoView {
    let app = use_app();
    view! {
        // The whole strip moves the window, also while the controls are hidden.
        <header class="lifted-bar" data-theme=move || app.page_colors().as_ref().map(theme_name) on:pointerdown=move |event| ask_window(&event, "drag")>
            <div class="pill">
                <button type="button" class="icon-only" aria-label="Close Picture in Picture" title="Close (Esc)" on:click=move |_| app.close_floating()>
                    <Icon glyph=Glyph::Close />
                </button>
            </div>
            <div class="lifted-title"><span class="pill">{title}</span></div>
            <div class="pill">
                <button
                    type="button"
                    class="icon-only"
                    aria-label="Back to Tab"
                    title=move || Command::PictureInPicture.hint(app, "Back to Tab")
                    on:click=move |_| app.return_to_tab()
                >
                    <Icon glyph=Glyph::FloatBack />
                </button>
            </div>
        </header>
    }
}

/// The buttons on the strip are no handles.
fn ask_window(event: &ev::PointerEvent, word: &str) {
    if event.button() == 0 && browser::closest(event.target(), "button").is_none() {
        event.prevent_default();
        browser::tell_window(word);
    }
}
