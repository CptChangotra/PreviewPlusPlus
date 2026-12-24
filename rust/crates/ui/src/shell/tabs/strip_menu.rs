use crate::{
    commands::{Command, CommandItem},
    state::use_app,
    widgets::{Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::prelude::*;
use model::session::{Session, Tab};

/// The menu of the empty part of the strip (Swift: TabStripEmptyContextMenu).
#[component]
pub fn StripMenu(at: PopupAt) -> impl IntoView {
    let app = use_app();
    let split =
        move || app.session.with(|session| session.active().filter(|tab| tab.is_split()).map(|tab: &Tab| tab.id));
    view! {
        <Menu at>
            <CommandItem command=Command::NewNote title="New Markdown Note" />
            <CommandItem command=Command::NewDocument title="New Document…" />
            <CommandItem command=Command::QuickOpen title="Quick Open…" />
            <CommandItem command=Command::ReopenClosed />
            {move || split().map(|tab| view! {
                <MenuLine />
                <MenuItem label="Swap Panes" press=move |()| app.session.update(|session| session.swap_panes(tab)) />
                <MenuItem label="Equalize Pane Sizes" press=move |()| app.session.update(|session| session.equalize(tab)) />
                <MenuItem label="Separate Tabs (Unsplit)" press=move |()| app.session.update(|session| session.unsplit(tab)) />
                <MenuItem label="Close All Tabs in Split" press=move |()| app.close_tab(tab) />
            })}
            <MenuLine />
            <MenuItem
                label="Close All Tabs"
                disabled=Signal::derive(move || app.session.with(|session| session.tabs.is_empty()))
                press=move |()| app.close(Session::close_all)
            />
        </Menu>
    }
}
