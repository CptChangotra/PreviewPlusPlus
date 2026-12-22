//! Full-text search over the workspace.

use super::palette::{Choice, Palette};
use crate::{
    browser::Debounce,
    state::{Jump, use_app},
};
use leptos::{prelude::*, task::spawn_local};
use model::search::SearchHit;
use std::sync::Arc;

/// One letter matches nearly everything and helps nobody.
const MIN_LENGTH: usize = 2;

#[component]
pub fn Search() -> impl IntoView {
    let app = use_app();
    let query = RwSignal::new(String::new());
    let hits = RwSignal::new(Vec::<SearchHit>::new());
    let is_searching = RwSignal::new(false);
    let debounce = Debounce::new(200);
    Effect::new(move || {
        let wanted = query.get();
        if wanted.trim().chars().count() < MIN_LENGTH {
            debounce.cancel();
            hits.set(Vec::new());
            is_searching.set(false);
            return;
        }
        is_searching.set(true);
        debounce.run(move || {
            let Some(project) = app.project() else { return };
            spawn_local(async move {
                let result = project.search(&wanted).await;
                // Only the answer to the latest question counts, and only while the palette is open.
                if query.try_get_untracked().as_ref() != Some(&wanted) {
                    return;
                }
                is_searching.set(false);
                match result {
                    Ok(results) => hits.set(results.hits),
                    Err(error) => app.report(error),
                }
            });
        });
    });
    let choices = Memo::new(move |_| {
        let choice = |hit: SearchHit| Choice {
            title: hit.snippet,
            detail: hit.path.clone(),
            hint: hit.place.label(),
            choose: Arc::new(move || app.open_at(&hit.path, Some(Jump::Place(hit.place)))),
        };
        hits.get().into_iter().map(choice).collect::<Vec<_>>()
    });
    let empty = Signal::derive(move || {
        let text = if is_searching.get() {
            "Searching…"
        } else if query.with(|query| query.trim().chars().count() < MIN_LENGTH) {
            "Looks inside PDFs, notes and books."
        } else {
            "Nothing contains that."
        };
        text.to_owned()
    });
    view! { <Palette label="Search inside all files" query choices empty /> }
}
