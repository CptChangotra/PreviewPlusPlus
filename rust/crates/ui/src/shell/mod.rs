//! The frame around the documents.

mod header;
mod notices;
mod panes;
mod sign_in;
mod tab_bar;
mod update_strip;
mod welcome;
mod workspace_menu;

use crate::{
    details::Details,
    overlays::Overlays,
    sidebar::{OpenDocuments, Sidebar},
    state::{App, Screen, use_app},
};
use header::Header;
use leptos::prelude::*;
use model::app::APP_NAME;
use notices::Notices;
use panes::Tabs;
use sign_in::SignIn;
use update_strip::UpdateStrip;
use welcome::Welcome;

#[component]
pub fn Root() -> impl IntoView {
    let app = App::start();
    provide_context(app);
    OpenDocuments::provide();
    let accent = move || app.current_workspace().map_or("rgb(97 166 122)", |workspace| workspace.color.css());
    Effect::new(move || {
        if let Some(root) = document().document_element() {
            let _ = root.set_attribute("data-theme", if app.is_dark.get() { "dark" } else { "light" });
            let _ = root.set_attribute("style", &format!("--workspace: {}", accent()));
        }
    });
    Effect::new(move || {
        let open = app.session.with(|session| session.focused().map(|pane| pane.title().to_owned()));
        document().set_title(&open.map_or(APP_NAME.to_owned(), |title| format!("{title} · {APP_NAME}")));
    });
    view! {
        {move || match app.screen.get() {
            Screen::Starting => view! { <div class="starting" aria-busy="true"></div> }.into_any(),
            Screen::SignIn => view! { <SignIn /> }.into_any(),
            Screen::Ready => view! { <Frame /> }.into_any(),
        }}
        <Notices />
        <UpdateStrip />
    }
}

#[component]
fn Frame() -> impl IntoView {
    let app = use_app();
    let sidebar =
        Memo::new(move |_| app.session.with(|session| session.sidebar.left_open) && app.workspace.get().is_some());
    let details =
        Memo::new(move |_| app.session.with(|session| session.sidebar.right_open) && app.workspace.get().is_some());
    let is_empty = Memo::new(move |_| app.session.with(|session| session.tabs.is_empty()));
    view! {
        <div class="frame">
            <Header />
            <div class="body">
                <Show when=move || sidebar.get()>
                    <Sidebar />
                </Show>
                <main class="content">
                    <Show when=move || is_empty.get()>
                        <Welcome />
                    </Show>
                    <Tabs />
                </main>
                <Show when=move || details.get()>
                    <Details />
                </Show>
            </div>
        </div>
        <Overlays />
    }
}
