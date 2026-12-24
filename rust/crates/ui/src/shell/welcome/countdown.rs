//! The card that offers the workspaces when a window opens (Swift: `workspaceAutoOpenOverlay`).

use crate::{
    browser::on_window_key,
    state::{Countdown, MOST_BOOKS, SECONDS, use_app},
    widgets::{Glyph, Icon},
};
use leptos::prelude::*;
use model::{
    file::file_name,
    workspace::{Workspace, WorkspaceKind},
};
use std::time::Duration;

/// More would not fit.
const MOST_GROUPS: usize = 4;

#[component]
pub fn CountdownCard() -> impl IntoView {
    let app = use_app();
    on_window_key(move |event| {
        if !event.default_prevented() && app.startup_key(&event) {
            event.prevent_default();
        }
    });
    // Built anew for every round, which starts its bar from the beginning.
    move || app.countdown.get().map(|countdown| view! { <Card countdown /> })
}

#[component]
fn Card(countdown: Countdown) -> impl IntoView {
    let app = use_app();
    let Countdown { shows_books, choice, .. } = countdown;
    let is_choice = choice.is_some();
    let left = RwSignal::new(SECONDS);
    if let Ok(tick) =
        set_interval_with_handle(move || left.update(|left| *left = left.saturating_sub(1)), Duration::from_secs(1))
    {
        on_cleanup(move || tick.clear());
    }
    let title = move || {
        let seconds = format!("in {}s", left.get().max(1));
        if is_choice {
            return "Open in a Workspace".to_owned();
        }
        match (shows_books, app.books().first(), app.last_workspace()) {
            (true, Some(book), _) => format!("Opening “{}” {seconds}", book.title),
            (true, None, _) => format!("Books — Staying Solo {seconds}"),
            (false, _, Some(last)) => format!("Opening “{}” {seconds}", last.name),
            (false, ..) => format!("Staying Solo {seconds}"),
        }
    };
    let keys = move || {
        let (what, other) = if shows_books { ("for book", "for workspaces") } else { ("for workspace", "for books") };
        view! {
            <p class="countdown-keys">
                <kbd>"1–9"</kbd>{what}
                <kbd>"B"</kbd>{other}
                <kbd>"Esc"</kbd>"for Solo"
            </p>
        }
    };
    let homes = choice.map(|(_, homes)| homes);
    let list = move || {
        if shows_books { view! { <Books /> }.into_any() } else { view! { <Places homes=homes.clone() /> }.into_any() }
    };
    view! {
        // A click beside the card stays without a workspace.
        <div class="countdown" on:mousedown=move |event| if event.target() == event.current_target() { app.stay_solo() }>
            <div class="countdown-card" role="dialog" aria-label="Open a workspace">
                <header>
                    <span class="countdown-ring" style:--seconds=format!("{SECONDS}s")>
                        <svg viewBox="0 0 34 34" aria-hidden="true"><circle cx="17" cy="17" r="15" /><circle class="left" cx="17" cy="17" r="15" /></svg>
                        <span>{move || left.get().max(1)}</span>
                    </span>
                    <div>
                        <h2 aria-live="polite">{title}</h2>
                        {if is_choice {
                            view! { <p>{move || format!("Opening Solo in {}s unless you pick a workspace", left.get().max(1))}</p> }.into_any()
                        } else {
                            keys().into_any()
                        }}
                    </div>
                    <button type="button" on:click=move |_| app.stay_solo()>"Stay Solo"</button>
                </header>
                <div class="countdown-bar" style:--seconds=format!("{SECONDS}s")><span></span></div>
                <div class="countdown-list">{list}</div>
            </div>
        </div>
    }
}

/// `homes` limits the workspaces to those that waiting files belong to.
#[component]
fn Places(homes: Option<Vec<uuid::Uuid>>) -> impl IntoView {
    let app = use_app();
    let is_choice = homes.is_some();
    let offered = move |place: &Workspace| homes.as_ref().is_none_or(|homes| homes.contains(&place.id));
    let row = move |(index, place): (usize, Workspace)| {
        let id = place.id;
        let is_last = !is_choice && untrack(|| app.last_workspace()).is_some_and(|last| last.id == id);
        view! {
            <button type="button" class="switcher-row" class:current=is_last on:click=move |_| app.choose_startup_workspace(id)>
                <span class="number">{index + 1}</span>
                <span class="workspace-dot" style:background=place.color.css()></span>
                <span class="switcher-name"><strong>{place.name}</strong><small>{file_name(&place.root).to_owned()}</small></span>
                {is_last.then(|| view! { <span class="countdown-note">"Last used"</span> })}
                <Icon glyph=Glyph::ChevronRight small=true />
            </button>
        }
    };
    let group = move |group: Workspace| {
        debug_assert_eq!(group.kind, WorkspaceKind::Group);
        let id = group.id;
        let count = match group.files.len() {
            1 => "1 file".to_owned(),
            count => format!("{count} files"),
        };
        view! {
            <button type="button" class="switcher-row group" on:click=move |_| app.switch_to(id)>
                <span class="group-sign" style:color=group.color.css()><Icon glyph=Glyph::Group /></span>
                <span class="switcher-name"><strong>{group.name}</strong><small>{count}</small></span>
                <Icon glyph=Glyph::ChevronRight small=true />
            </button>
        }
    };
    let groups = move || {
        let groups: Vec<_> = app.solo_groups().into_iter().take(MOST_GROUPS).collect();
        (!is_choice && !groups.is_empty())
            .then(|| view! { <h3>"Solo Groups"</h3>{groups.into_iter().map(group).collect_view()} })
    };
    let rows = move || {
        let all = app.folder_workspaces().into_iter().enumerate();
        all.filter(|(_, place)| offered(place)).map(row).collect_view()
    };
    view! { {rows} {groups} }
}

#[component]
fn Books() -> impl IntoView {
    let app = use_app();
    let row = move |(index, book): (usize, model::recent::Recent)| {
        let title = book.title.clone();
        let place = book.place.as_ref().map(|place| place.label());
        view! {
            <button type="button" class="switcher-row" class:current=index == 0 on:click=move |_| app.open_recent(book.clone())>
                <span class="number">{index + 1}</span>
                <Icon glyph=Glyph::Book />
                <span class="switcher-name"><strong>{title}</strong><small>{place}</small></span>
                {(index == 0).then(|| view! { <span class="countdown-note">"Last read"</span> })}
                <Icon glyph=Glyph::ChevronRight small=true />
            </button>
        }
    };
    move || {
        let books: Vec<_> = app.books().into_iter().take(MOST_BOOKS).enumerate().collect();
        if books.is_empty() {
            return view! { <p class="countdown-empty">"No recent books yet — press B for workspaces or Esc."</p> }
                .into_any();
        }
        books.into_iter().map(row).collect_view().into_any()
    }
}
