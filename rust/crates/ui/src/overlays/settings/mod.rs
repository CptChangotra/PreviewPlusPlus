//! The settings window (Swift: SettingsView.swift).

mod about;
mod form;
mod markdown;
mod search;
mod text_boxes;
mod updates;
mod views;
mod workspace;
mod workspaces;

use crate::{
    state::{SettingsTab, use_app},
    widgets::{Dialog, Glyph, Icon, IconButton},
};
use leptos::prelude::*;

const TABS: [(SettingsTab, &str, Glyph); 6] = [
    (SettingsTab::Workspaces, "Workspaces", Glyph::Folder),
    (SettingsTab::Views, "Panels & Views", Glyph::Sidebar),
    (SettingsTab::Markdown, "Markdown", Glyph::Document),
    (SettingsTab::Search, "Search", Glyph::Search),
    (SettingsTab::Updates, "Updates", Glyph::Update),
    (SettingsTab::About, "About", Glyph::Info),
];

#[component]
pub fn SettingsDialog() -> impl IntoView {
    let app = use_app();
    let tab = app.settings_tab;
    view! {
        <Dialog label="Settings" class="settings" close=move |()| app.close_overlay()>
            <header class="settings-tabs" role="tablist">
                {TABS.map(|(option, title, glyph)| view! {
                    <button
                        type="button"
                        role="tab"
                        class:active=move || tab.get() == option
                        aria-selected=move || (tab.get() == option).to_string()
                        on:click=move |_| tab.set(option)
                    >
                        <Icon glyph />
                        {title}
                    </button>
                }).collect_view()}
                <IconButton glyph=Glyph::Close label="Close" press=move |_| app.close_overlay() />
            </header>
            <div class="settings-page" role="tabpanel">
                {move || match tab.get() {
                    SettingsTab::Workspaces => view! { <workspaces::Workspaces /> }.into_any(),
                    SettingsTab::Views => view! { <views::Views /> }.into_any(),
                    SettingsTab::Markdown => view! { <markdown::Markdown /> }.into_any(),
                    SettingsTab::Search => view! { <search::SearchKinds /> }.into_any(),
                    SettingsTab::Updates => view! { <updates::Updates /> }.into_any(),
                    SettingsTab::About => view! { <about::About /> }.into_any(),
                }}
            </div>
        </Dialog>
    }
}
