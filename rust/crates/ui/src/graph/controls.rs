//! The pill with the controls (Swift: controlBar and filtersPopover in WorkspaceGraphView.swift).

use super::scene::{Scene, now};
use crate::{
    browser,
    widgets::{Glyph, Icon, IconButton, Popup, PopupAt},
};
use graph::Filters;
use leptos::prelude::*;

#[component]
pub fn ControlBar(scene: Scene) -> impl IntoView {
    let filters = scene.filters;
    let filters_at: PopupAt = RwSignal::new(None);
    let is_local = move || filters.with(|filters| filters.is_local);
    let scope = move |local: bool, label: &'static str, glyph, title: &'static str| {
        view! {
            <button
                type="button"
                class:active=move || is_local() == local
                aria-pressed=move || (is_local() == local).to_string()
                title=title
                on:click=move |_| filters.update(|filters| filters.is_local = local)
            >
                <Icon glyph />
                {label}
            </button>
        }
    };
    view! {
        <div class="graph-pill graph-controls">
            <div class="graph-scope" role="group" aria-label="Scope">
                {scope(false, "Global", Glyph::Globe, "Show the whole workspace")}
                {scope(true, "Local", Glyph::Scope, "Show links around the current note")}
            </div>
            <Show when=is_local><Depth filters /></Show>
            <Search scene />
            <button
                type="button"
                class="icon-only"
                title="Graph Filters"
                aria-label="Graph Filters"
                on:click=move |event| filters_at.set(browser::below(&event))
            >
                <Icon glyph=Glyph::Filter />
            </button>
            <button
                type="button"
                class="icon-only"
                title="Fit All Nodes"
                aria-label="Fit All Nodes"
                on:click=move |_| scene.change(|stage| stage.fit(Some(now())))
            >
                <Icon glyph=Glyph::Expand />
            </button>
            <button
                type="button"
                class="icon-only"
                title=move || if scene.is_list.get() { "Visual Graph" } else { "Accessible List View" }
                aria-label=move || if scene.is_list.get() { "Switch to Visual Graph" } else { "Switch to Accessible Table" }
                on:click=move |_| {
                    scene.is_list.update(|is_list| *is_list = !*is_list);
                    scene.draw();
                }
            >
                <Icon glyph=Signal::derive(move || if scene.is_list.get() { Glyph::Graph } else { Glyph::List }) />
            </button>
        </div>
        <Popup at=filters_at class="graph-filters"><FilterList scene /></Popup>
    }
}

/// How many links away from the current note.
#[component]
fn Depth(filters: RwSignal<Filters>) -> impl IntoView {
    let depth = move || filters.with(|filters| filters.depth);
    let step = move |by: isize| filters.update(|filters| filters.depth = filters.depth.saturating_add_signed(by));
    view! {
        <span class="graph-depth">{move || format!("Depth {}", depth())}</span>
        <span class="graph-steps">
            <IconButton label="Less" glyph=Glyph::Minus disabled=Signal::derive(move || depth() <= 1) press=move |_| step(-1) />
            <IconButton
                label="More"
                glyph=Glyph::Plus
                disabled=Signal::derive(move || depth() >= Filters::DEEPEST)
                press=move |_| step(1)
            />
        </span>
    }
}

#[component]
fn Search(scene: Scene) -> impl IntoView {
    let query = scene.query;
    view! {
        <label class="graph-search">
            <Icon glyph=Glyph::Search />
            <input
                type="text"
                placeholder="Filter notes…"
                aria-label="Filter notes"
                spellcheck="false"
                prop:value=query
                on:input=move |event| query.set(event_target_value(&event))
                on:keydown=move |event| {
                    if event.key() == "Escape" && !query.with_untracked(String::is_empty) {
                        event.stop_propagation();
                        query.set(String::new());
                    }
                }
            />
            <Show when=move || !query.with(String::is_empty)>
                <button type="button" class="icon-only" aria-label="Clear" on:click=move |_| query.set(String::new())>
                    <Icon glyph=Glyph::Close />
                </button>
            </Show>
        </label>
    }
}

#[component]
fn FilterList(scene: Scene) -> impl IntoView {
    let filters = scene.filters;
    let folders = move || {
        scene.revision.track();
        scene.stage.with_value(|stage| stage.snapshot.folders.clone())
    };
    let check = move |label: String, get: Signal<bool>, set: Callback<bool>| {
        view! {
            <label>
                <input type="checkbox" prop:checked=get on:change=move |event| set.run(event_target_checked(&event)) />
                {label}
            </label>
        }
    };
    let option = move |label: &str, get: fn(&Filters) -> bool, set: fn(&mut Filters, bool)| {
        check(
            label.to_owned(),
            Signal::derive(move || filters.with(get)),
            Callback::new(move |is_on| filters.update(|filters| set(filters, is_on))),
        )
    };
    let folder = move |name: String| {
        let (shown, changed) = (name.clone(), name.clone());
        check(
            name,
            Signal::derive(move || filters.with(|filters| !filters.left_out.contains(&shown))),
            Callback::new(move |is_on| {
                filters.update(|filters| {
                    if is_on {
                        filters.left_out.remove(&changed)
                    } else {
                        filters.left_out.insert(changed.clone())
                    };
                });
            }),
        )
    };
    view! {
        <h3>"Graph Filters"</h3>
        {option("Show Orphans", |filters| filters.orphans, |filters, is_on| filters.orphans = is_on)}
        {option("Show Attachments", |filters| filters.attachments, |filters, is_on| filters.attachments = is_on)}
        {option("Show Unresolved Links", |filters| filters.unresolved, |filters, is_on| filters.unresolved = is_on)}
        {move || (!folders().is_empty()).then(|| view! {
            <hr />
            <h3>"Folders"</h3>
            {folders().into_iter().map(folder).collect_view()}
        })}
    }
}
