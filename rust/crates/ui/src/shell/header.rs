use super::{tab_bar::TabBar, workspace_menu::WorkspaceMenu};
use crate::{
    commands::Command,
    state::use_app,
    widgets::{Glyph, IconButton},
};
use leptos::prelude::*;

#[component]
pub fn Header() -> impl IntoView {
    view! {
        <header class="header">
            <div class="header-start">
                <CommandButton glyph=Glyph::Sidebar command=Command::ToggleSidebar />
                <WorkspaceMenu />
            </div>
            <TabBar />
            <div class="header-end">
                <CommandButton glyph=Glyph::Search command=Command::Search />
                <CommandButton glyph=Glyph::Graph command=Command::OpenGraph />
                <CommandButton glyph=Glyph::Settings command=Command::Settings />
                <CommandButton glyph=Glyph::Details command=Command::ToggleDetails />
            </div>
        </header>
    }
}

#[component]
fn CommandButton(glyph: Glyph, command: Command) -> impl IntoView {
    let app = use_app();
    let label = format!("{} ({})", command.label(), command.keys().label());
    view! { <IconButton glyph label press=move |_| command.run(app) /> }
}
