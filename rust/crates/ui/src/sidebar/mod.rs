//! What the left island shows: one of five spaces (Swift: LeftSidebarView.swift, Views/Sidebar/).

mod files;
mod notes;
mod pages;
mod sections;
mod tabs;

pub use tabs::OpenTabs;

use crate::{
    commands::Command,
    state::use_app,
    widgets::{Glyph, Icon},
};
use leptos::prelude::*;
use model::session::SidebarPanel;

#[component]
pub fn Sidebar() -> impl IntoView {
    let app = use_app();
    let space = Memo::new(move |_| app.space());
    let is_visible = move |space| app.settings.with(|settings| settings.views.is_visible(space));
    view! {
        <div class="space-panel" class:steered=app.steering.is_in_list>
            {move || match space.get() {
                None => view! {
                    <SpaceEmpty glyph=Glyph::Gear title="No Spaces" text="All spaces of this island are turned off in Settings." />
                }
                .into_any(),
                Some(SidebarPanel::Files) => view! { <files::Files /> }.into_any(),
                Some(SidebarPanel::Pages) => view! { <pages::Pages /> }.into_any(),
                Some(SidebarPanel::Notes) => view! { <notes::Notes /> }.into_any(),
                Some(SidebarPanel::Sections) => view! { <sections::Sections /> }.into_any(),
                Some(SidebarPanel::Tabs) => view! { <OpenTabs /> }.into_any(),
            }}
        </div>
        <nav class="space-switcher" aria-label="Sidebar spaces">
            {SidebarPanel::ALL.map(|option| view! {
                <button
                    type="button"
                    class:hidden=move || !is_visible(option)
                    class:active=move || space.get() == Some(option)
                    title=move || Command::Space(option).hint(app, option.label())
                    aria-label=option.label()
                    aria-pressed=move || (space.get() == Some(option)).to_string()
                    on:click=move |_| app.session.update(|session| session.sidebar.panel = option)
                >
                    <Icon glyph=glyph(option) />
                </button>
            }).collect_view()}
        </nav>
    }
}

const fn glyph(space: SidebarPanel) -> Glyph {
    match space {
        SidebarPanel::Files => Glyph::Books,
        SidebarPanel::Pages => Glyph::Pencil,
        SidebarPanel::Notes => Glyph::Brain,
        SidebarPanel::Sections => Glyph::Pin,
        SidebarPanel::Tabs => Glyph::Eye,
    }
}

/// The first line of a space. Its buttons are the children.
#[component]
fn SpaceHeader(
    #[prop(optional)] glyph: Option<Glyph>,
    #[prop(into)] title: Signal<String>,
    #[prop(into, optional)] count: Signal<Option<usize>>,
    #[prop(optional)] children: Option<Children>,
) -> impl IntoView {
    view! {
        <header class="space-header">
            {glyph.map(|glyph| view! { <Icon glyph /> })}
            <h2 title=title>{title}</h2>
            {move || count.get().map(|count| view! { <span class="count">{count}</span> })}
            {children.map(|children| children())}
        </header>
    }
}

/// What a space says when it has nothing to show.
#[component]
fn SpaceEmpty(
    glyph: Glyph,
    #[prop(into)] title: String,
    #[prop(into)] text: String,
    #[prop(optional)] children: Option<Children>,
) -> impl IntoView {
    view! {
        <div class="space-empty">
            <Icon glyph=glyph />
            <strong>{title}</strong>
            <p>{text}</p>
            {children.map(|children| children())}
        </div>
    }
}
