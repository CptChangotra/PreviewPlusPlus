use super::{GroupRow, List};
use crate::{
    browser,
    state::{delete_workspace_question, use_app},
    widgets::{Glyph, Icon, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{file::file_name, workspace::Workspace};

/// A workspace. Its groups come out below it while the pointer is there, or for good with the arrow.
#[component]
pub fn WorkspaceRow(number: usize, workspace: Workspace, list: List) -> impl IntoView {
    let app = use_app();
    let id = workspace.id;
    let is_current = move || app.workspace.get() == Some(id);
    let is_home = Memo::new(move |_| app.home().is_some_and(|home| home.id == id));
    let menu = PopupAt::new(None);
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        menu.set(Some(browser::pointer(&event)));
    };
    let open = move || list.then(app, move |app| app.switch_to(id));
    let folder = file_name(&workspace.root).to_owned();
    let workspace = StoredValue::new(workspace);
    let delete = move |()| {
        let question = delete_workspace_question(app, &workspace.get_value());
        list.then(app, move |app| app.ask(question));
    };

    let groups = Memo::new(move |_| app.groups_in(id));
    let has_groups = Memo::new(move |_| groups.with(|groups| !groups.is_empty()));
    let is_pinned = RwSignal::new(is_home.get_untracked());
    let is_hovered = RwSignal::new(false);
    let shows_groups = move || has_groups.get() && (is_pinned.get() || is_hovered.get());

    let is_target = RwSignal::new(false);
    let is_foreign = move || {
        let dragged = list.dragged.get_untracked()?;
        untrack(|| app.place(dragged)).filter(|group| group.parent != Some(id)).map(|group| group.id)
    };
    let drag_over = move |event: ev::DragEvent| {
        if is_foreign().is_some() {
            event.prevent_default();
            is_target.set(true);
        }
    };
    let drop = move |event: ev::DragEvent| {
        event.prevent_default();
        is_target.set(false);
        is_foreign().into_iter().for_each(|group| app.assign_group(group, id));
    };
    let Workspace { name, root, color, .. } = workspace.get_value();
    let hint = format!("Show groups in {name}");
    view! {
        <div
            class="switcher-place"
            on:pointerenter=move |_| is_hovered.set(true)
            on:pointerleave=move |_| is_hovered.set(false)
            on:dragover=drag_over
            on:dragleave=move |_| is_target.set(false)
            on:drop=drop
        >
            <div class="switcher-row" class:current=is_current class:drop-target=is_target on:contextmenu=context_menu>
                <button type="button" class="switcher-main" title=root on:click=move |_| open()>
                    <span class="number">{number}</span>
                    <span class="workspace-dot" style:background=color.css()></span>
                    <span class="switcher-name"><strong>{name}</strong><small>{folder}</small></span>
                    <Show when=is_current><Icon glyph=Glyph::Check /></Show>
                </button>
                <Show when=move || has_groups.get()>
                    <button
                        type="button"
                        class="switcher-arrow"
                        class:open=shows_groups
                        title=hint.clone()
                        aria-label=hint.clone()
                        aria-expanded=move || shows_groups().to_string()
                        on:click=move |_| is_pinned.update(|pinned| *pinned ^= true)
                    >
                        <Icon glyph=Glyph::ChevronRight small=true />
                    </button>
                </Show>
            </div>
            <Show when=shows_groups>
                <div class="switcher-groups">
                    {move || groups.get().into_iter().map(|group| view! { <GroupRow group list /> }).collect_view()}
                </div>
            </Show>
        </div>
        <Menu at=menu>
            <MenuItem label="Open Workspace" press=move |()| open() />
            <MenuItem label="Open in New Window" press=move |()| list.then(app, move |app| app.open_place_in_window(id)) />
            <MenuLine />
            <MenuItem label="Delete Workspace…" danger=true press=delete />
        </Menu>
    }
}
