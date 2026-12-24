use crate::state::use_app;
use leptos::prelude::*;
use model::workspace::{WorkspaceColor, WorkspaceUpdate};

/// The colour of the open workspace or group.
#[component]
pub fn Colors() -> impl IntoView {
    let app = use_app();
    let dot = move |color: WorkspaceColor| {
        let is_current = move || app.current_workspace().is_some_and(|workspace| workspace.color == color);
        let choose = move |_| {
            if let Some(id) = app.workspace.get_untracked() {
                app.change_workspace(id, WorkspaceUpdate { color: Some(color), ..Default::default() });
            }
        };
        view! {
            <button
                type="button"
                class="color-dot"
                class:active=is_current
                style:background=color.css()
                title=color.label()
                aria-label=color.label()
                aria-pressed=move || is_current().to_string()
                on:click=choose
            ></button>
        }
    };
    let label = move || if app.current_group().is_some() { "Group Color" } else { "Color" };
    view! { <div class="switcher-colors"><span>{label}</span>{WorkspaceColor::ALL.map(dot).collect_view()}</div> }
}
