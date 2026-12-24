use super::switcher::Switcher;
use crate::{
    browser,
    state::use_app,
    widgets::{Glyph, Icon, Popup, PopupAt},
};
use leptos::prelude::*;
use model::workspace::SOLO;

/// The number and name of the workspace, and of the group in it (Swift: WorkspaceMenuPillView).
/// `compact` leaves out what the number says already.
#[component]
pub fn WorkspacePill(#[prop(optional)] compact: bool) -> impl IntoView {
    let app = use_app();
    let at = PopupAt::new(None);
    let number = move || {
        let home = app.home()?;
        app.folder_workspaces().iter().position(|workspace| workspace.id == home.id).map(|index| index + 1)
    };
    // The macOS app has the same signs for a window without a workspace.
    let sign = move || match number() {
        Some(number) => Some(number.to_string()),
        None if app.current_group().is_some() => None,
        None if app.workspace.get().is_some() => Some("🪟".to_owned()),
        None => Some("📚".to_owned()),
    };
    let home = move || match app.current_workspace() {
        Some(_) if app.current_group().is_some() => app.home().map(|home| home.name),
        Some(place) => Some(place.name),
        None => Some(SOLO.to_owned()),
    };
    let group = move || {
        let name = app.current_group()?.name;
        let has_home = app.home().is_some();
        Some(view! {
            {has_home.then(|| view! { <span class="workspace-between">">>"</span> })}
            <Icon glyph=Glyph::Group />
            <span class="workspace-name of-group">{name}</span>
        })
    };
    let title = move || app.current_workspace().map_or(SOLO.to_owned(), |place| app.header_title(&place));
    view! {
        <button
            type="button"
            class="workspace-pill"
            class:compact=compact
            aria-haspopup="dialog"
            title=move || at.get().is_none().then(|| format!("{} — Switch Workspace, Group, Folder, or Color", title()))
            on:click=move |event| at.set(browser::below(&event))
        >
            {move || sign().map(|sign| view! { <span class="workspace-number">{sign}</span> })}
            {move || home().map(|name| view! { <span class="workspace-name" class:of-home=move || app.current_group().is_some()>{name}</span> })}
            {group}
            <Icon glyph=Glyph::ChevronDown small=true />
        </button>
        <Popup at class="switcher">
            <Switcher close=move |()| at.set(None) />
        </Popup>
    }
}
