//! The button in the upper right corner. The first click asks which site to open. (Swift: AskButton.swift)

use crate::{
    browser,
    state::{OpenDocument, use_app},
    widgets::{Glyph, Icon, Popup, PopupAt},
};
use leptos::{ev, prelude::*};
use model::ask::AskSite;

#[component]
pub fn AskButton() -> impl IntoView {
    let app = use_app();
    let chooser = PopupAt::new(None);
    let document = move || app.focused_document();
    // Going to another document or chapter gives up what is being read for this one.
    let target = Memo::new(move |_| {
        app.session.with(|session| {
            session.focused().map(|pane| {
                let is_book = pane.kind == model::document::DocumentKind::Epub;
                (pane.id, pane.path.clone(), is_book.then_some(pane.view.page))
            })
        })
    });
    Effect::watch(move || target.get(), move |_, _, _| app.stop_asking(), false);
    let site = move || app.settings.with(|settings| settings.ask_site);
    let label = move || site().map_or("Ask".to_owned(), |site| format!("Ask {}", site.label()));
    let part = move || match document() {
        Some(OpenDocument::Pdf(_)) => "this PDF (or chapter, if it is long)",
        Some(OpenDocument::Book(_)) => "this chapter",
        Some(OpenDocument::Picture(_)) => "the text in this image",
        _ => "this file",
    };
    let hint = move || match document() {
        None => "Open a document to ask about it".to_owned(),
        _ if app.is_asking() => "Reading the text… Click to cancel".to_owned(),
        _ => format!("{}: copies {} and your selection, then opens the site", label(), part()),
    };
    let press = move |event: ev::MouseEvent| {
        if untrack(|| app.is_asking()) {
            app.stop_asking();
        } else if let Some(site) = untrack(site) {
            app.ask_site(site);
        } else {
            chooser.set(browser::below(&event));
        }
    };
    view! {
        <button
            type="button"
            class="icon-only"
            title=hint
            aria-label=move || if app.is_asking() { "Cancel Reading This Document".to_owned() } else { label() }
            disabled=move || document().is_none()
            // The click must not take the selection away.
            on:mousedown=move |event| event.prevent_default()
            on:click=press
        >
            {move || if app.is_asking() {
                view! { <span class="spinner"></span> }.into_any()
            } else {
                view! { <Icon glyph=Glyph::AskBubble /> }.into_any()
            }}
        </button>
        <Popup at=chooser class="ask-chooser">
            <h3>"Where do you want to ask?"</h3>
            <div class="ask-sites">
                {AskSite::ALL.map(|site| view! {
                    <button
                        type="button"
                        on:mousedown=move |event| event.prevent_default()
                        on:click=move |_| {
                            chooser.set(None);
                            app.change_settings(|settings| settings.choose_ask_site(site));
                            app.ask_site(site);
                        }
                    >{site.label()}</button>
                }).collect_view()}
            </div>
            <p>"Preview++ copies the text. Nothing is sent until you paste it."</p>
        </Popup>
    }
}
