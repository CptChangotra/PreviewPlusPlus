//! Searches the text of all files (Swift: WorkspaceContentSearchView.swift).
//!
//! * `looking` asks the server, one step after the other.
//! * `row` shows one match.
//! * `footer` has the keys and the choice of file types.

mod footer;
mod looking;
mod row;

use super::palette::{PaletteEmpty, PaletteFrame, Scope, show_nearest};
use crate::{
    browser::{copy_text, on_window_key},
    find::{FindOptionsControls, flip_option},
    state::{App, use_app},
    widgets::{Glyph, PopupAt},
};
use footer::Footer;
use leptos::{html, prelude::*};
use looking::{State, look};
use model::{citation::quote, document::DocumentKind, search::SearchHit};
use row::Row;
use std::{sync::Arc, time::Duration};

/// The open panel.
#[derive(Clone, Copy)]
struct Panel {
    app: App,
    query: RwSignal<String>,
    kind: RwSignal<Option<DocumentKind>>,
    hits: RwSignal<Vec<Arc<SearchHit>>>,
    state: RwSignal<State>,
    selected: RwSignal<usize>,
    /// The match that was copied a moment ago.
    copied: RwSignal<Option<usize>>,
    /// The match whose menu is open.
    menu: RwSignal<usize>,
    menu_at: PopupAt,
}

impl Panel {
    fn hit(self, index: usize) -> Option<Arc<SearchHit>> {
        self.hits.with_untracked(|hits| hits.get(index).cloned())
    }

    fn open(self, index: usize, in_new_tab: bool) {
        if let Some(hit) = self.hit(index) {
            let query = self.query.get_untracked();
            self.app.close_overlay();
            self.app.open_match(query, SearchHit::clone(&hit), in_new_tab);
        }
    }

    /// Copies a match as a quote that leads back to its file.
    fn copy(self, index: usize) {
        let Some(hit) = self.hit(index).filter(|hit| hit.can_copy) else { return };
        copy_text(&quote(if hit.is_name { "" } else { &hit.snippet }, &hit.path, hit.place));
        self.app.tell("Copied as Markdown");
        self.copied.set(Some(index));
        let copied = self.copied;
        let forget = move || {
            if copied.try_get_untracked().flatten() == Some(index) {
                copied.set(None);
            }
        };
        set_timeout(forget, Duration::from_millis(1500));
    }
}

#[component]
pub fn Search(start: String) -> impl IntoView {
    let app = use_app();
    let panel = Panel {
        app,
        query: RwSignal::new(start),
        kind: RwSignal::new(None),
        hits: RwSignal::default(),
        state: RwSignal::new(State::Done),
        selected: RwSignal::new(0),
        copied: RwSignal::new(None),
        menu: RwSignal::new(0),
        menu_at: RwSignal::new(None),
    };
    look(panel);
    let place = untrack(|| app.current_workspace());
    let name = place.map_or_else(|| "Open Tabs".to_owned(), |place| place.name);
    let list = NodeRef::<html::Ul>::new();
    let count = Memo::new(move |_| panel.hits.with(Vec::len));
    let step = move |by: isize| {
        let count = count.get_untracked() as isize;
        if count > 0 {
            panel.selected.update(|index| *index = (*index as isize + by).rem_euclid(count) as usize);
            show_nearest(list, panel.selected.get_untracked());
        }
    };
    on_window_key(move |event| {
        let is_copy = event.alt_key() && event.shift_key() && !event.ctrl_key() && event.code() == "KeyC";
        if is_copy {
            panel.copy(panel.selected.get_untracked());
        }
        if is_copy || flip_option(app.find_options, &event) {
            event.prevent_default();
        }
    });
    let scope = Scope { glyph: Glyph::TextSearch, name: name.clone(), ..Scope::default() };
    let empty = Signal::derive(move || match panel.state.get() {
        State::Invalid => "Invalid pattern. Turn off .* for a literal search.".to_owned(),
        _ if panel.query.with(String::is_empty) => {
            format!("Search file names and text in {name}, including scanned pages.")
        }
        State::Searching => "Searching…".to_owned(),
        State::Done => format!("No matches for “{}”", panel.query.get()),
    });
    let empty_glyph = Signal::derive(move || match panel.state.get() {
        State::Invalid => Glyph::Warning,
        _ if panel.query.with(String::is_empty) => Glyph::TextSearch,
        _ => Glyph::Search,
    });
    view! {
        <PaletteFrame
            scope=Signal::stored(scope)
            placeholder=Signal::stored("Search text in files…".to_owned())
            query=panel.query
            step
            submit=move |has_ctrl| panel.open(panel.selected.get_untracked(), has_ctrl)
            extras=move || view! {
                <Show when=move || panel.state.get() == State::Searching><span class="spinner" /></Show>
                <FindOptionsControls options=app.find_options />
            }
            footer=move || view! { <Footer panel /> }
        >
            <Show when=move || { count.get() > 0 } fallback=move || view! { <PaletteEmpty text=empty glyph=empty_glyph /> }>
                <ul class="palette-list matches" role="listbox" node_ref=list>
                    <For each=move || 0..count.get() key=move |index| panel.key(*index) let:index>
                        <Row panel index />
                    </For>
                </ul>
                <row::RowMenu panel />
            </Show>
        </PaletteFrame>
    }
}

impl Panel {
    /// Rows stay as they are while more of them arrive.
    fn key(self, index: usize) -> (usize, usize) {
        (index, self.hit(index).map_or(0, |hit| Arc::as_ptr(&hit).addr()))
    }
}
