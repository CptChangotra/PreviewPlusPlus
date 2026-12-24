//! The bar and the list of tabs that come down from the top of a window in full screen
//! (Swift: WorkspaceWindowView+FullScreen.swift).

use crate::{
    browser::{self, Debounce},
    shell::{
        main_menu::MainMenu,
        pills::{Controls, NavigationPill},
        tabs::TabAdders,
        workspaces::WorkspacePill,
    },
    sidebar::OpenTabs,
    state::use_app,
};
use leptos::{ev, prelude::*};

/// How high the bar is, as `--header` says. The pointer calls it from anywhere in there.
const BAR: i32 = 34;
/// What belongs to the bar: itself, the list below it, and whatever was opened from them.
const PARTS: &str = ".full-screen-navigation, .popup, .submenu";
/// Allows time to cross the seam between the bar and the list.
const LINGER: u64 = 150;

#[component]
pub fn FullScreenBar() -> impl IntoView {
    let app = use_app();
    let is_open = use_opening();
    let is_empty = Memo::new(move |_| app.session.with(|session| session.tabs.is_empty()));
    view! {
        <Show when=move || is_open.get()>
            <div class="full-screen-navigation">
                <div class="full-bar">
                    <MainMenu />
                    <WorkspacePill />
                    <span class="pill-line"></span>
                    <TabAdders />
                    <span class="space"></span>
                    <NavigationPill />
                    <div class="full-controls compact"><Controls /></div>
                </div>
                <Show when=move || !is_empty.get()>
                    <div class="full-tabs island"><OpenTabs /></div>
                </Show>
            </div>
        </Show>
    }
}

/// Whether the bar is open, which the pointer decides.
fn use_opening() -> RwSignal<bool> {
    let is_open = RwSignal::new(false);
    let closing = Debounce::new(LINGER);
    let is_leaving = StoredValue::new(false);
    // What was opened from the bar would vanish together with it.
    let close = move || {
        if document().query_selector(".popup").ok().flatten().is_none() {
            is_open.set(false);
        }
        is_leaving.set_value(false);
    };
    let moved = window_event_listener(ev::pointermove, move |event| {
        if event.client_y() < BAR || browser::closest(event.target(), PARTS).is_some() {
            closing.cancel();
            is_leaving.set_value(false);
            if !is_open.get_untracked() {
                is_open.set(true);
            }
        } else if is_open.get_untracked() && !is_leaving.get_value() {
            is_leaving.set_value(true);
            closing.run(close);
        }
    });
    on_cleanup(move || moved.remove());
    is_open
}
