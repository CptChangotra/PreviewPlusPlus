//! Opens a file by its name (Swift: QuickOpenAddressBar.swift).

mod range;

use super::palette::{BESIDE, Choice, Hint, How, Palette};
use crate::{
    api,
    browser::Debounce,
    state::{App, Overlay, SettingsTab, use_app},
    widgets::{Glyph, Icon},
};
use leptos::{prelude::*, task::spawn_local};
use model::quick_open::{FoundFile, IN_WORKSPACE, best_matches};
use range::{Range, has_place};
use std::sync::Arc;

const HINTS: &[Hint] = &[("↑↓", "Select"), ("↩", "New Tab"), (BESIDE, "Open in Split")];

/// `folder` is the only one to be searched at first.
#[component]
pub fn QuickOpen(folder: Option<String>) -> impl IntoView {
    let app = use_app();
    let query = RwSignal::new(String::new());
    let start = match folder {
        Some(folder) => Range::Folder(folder),
        None if has_place(app) => Range::Place,
        None => Range::Computer,
    };
    let range = RwSignal::new(start);
    let has_kinds = app.settings.with_untracked(|settings| !settings.search_kinds.is_empty());
    let files = Memo::new(move |_| range.with(|range| range.files(app)));
    let on_computer = use_computer_search(app, range, query);
    let choices = Memo::new(move |_| {
        let found = if range.with(|range| *range == Range::Computer) {
            on_computer.get()
        } else {
            query.with(|query| files.with(|files| best_matches(files, query, IN_WORKSPACE, true)))
        };
        found.into_iter().map(|file| choice(app, file)).collect::<Vec<_>>()
    });
    let can_widen = has_place(app) || app.session.with_untracked(|session| !session.tabs.is_empty());
    let widen = can_widen.then(|| Callback::new(move |()| range.update(|range| *range = range.next())));
    let set_up = move |_| {
        app.settings_tab.set(SettingsTab::Search);
        app.show_overlay(Overlay::Settings);
    };
    view! {
        <Palette
            scope=Signal::derive(move || range.with(|range| range.scope(app)))
            placeholder=Signal::derive(move || range.with(|range| range.placeholder(app)))
            query
            choices
            empty=Signal::derive(move || {
                if has_kinds {
                    range.with(|range| range.nothing_found(app))
                } else {
                    "Enable a file format in Settings → Search.".to_owned()
                }
            })
            help=move || (!has_kinds).then(|| view! {
                <button type="button" on:click=set_up><Icon glyph=Glyph::Gear small=true />"Open Search Settings…"</button>
            })
            hints=HINTS
            widen
            widen_label=Signal::derive(move || range.with(|range| range.next_label(app)))
        />
    }
}

fn choice(app: App, file: FoundFile) -> Choice {
    // What was found on the computer may be part of the workspace.
    let path = untrack(|| app.current_workspace()).map_or_else(|| file.path.clone(), |place| place.local(&file.path));
    Choice {
        glyph: Glyph::for_kind(file.kind),
        tag: app.tag_of(&path),
        detail: if file.location == file.name { String::new() } else { file.location },
        title: file.name,
        hint: String::new(),
        choose: Arc::new(move |how| app.open_found(&path, how)),
    }
}

/// The files of the whole computer, while they are asked for.
fn use_computer_search(app: App, range: RwSignal<Range>, query: RwSignal<String>) -> ReadSignal<Vec<FoundFile>> {
    let (found, set_found) = signal(Vec::new());
    let debounce = Debounce::new(120);
    Effect::new(move || {
        let wanted = query.get();
        if range.with(|range| *range != Range::Computer) {
            return debounce.cancel();
        }
        debounce.run(move || {
            spawn_local(async move {
                let result = api::search_computer(&wanted).await;
                // Only the answer to the latest question counts, and only while the palette is open.
                if query.try_get_untracked().as_ref() != Some(&wanted) {
                    return;
                }
                match result {
                    Ok(files) => set_found.set(files),
                    Err(error) => app.report(error),
                }
            });
        });
    });
    found
}

impl App {
    /// Opens a file that may lie anywhere.
    fn open_found(self, path: &str, how: How) {
        let place = untrack(|| self.current_workspace());
        let is_here = place.is_some_and(|place| place.has_all(&[place.absolute(path)]));
        match how {
            _ if !is_here => self.open_files(vec![path.to_owned()]),
            How::Plain => self.open_at(path, None),
            How::NewTab => self.open(path),
            How::Beside => self.open_beside(path),
        }
    }
}
