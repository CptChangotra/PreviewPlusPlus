use super::List;
use crate::{
    browser,
    state::{App, Question, use_app},
    widgets::{Glyph, Icon, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use model::workspace::{NewSolo, Workspace};

#[component]
pub fn GroupRow(group: Workspace, list: List) -> impl IntoView {
    let app = use_app();
    let id = group.id;
    let is_current = move || app.workspace.get() == Some(id);
    let menu = PopupAt::new(None);
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        menu.set(Some(browser::pointer(&event)));
    };
    let open = move || list.then(app, move |app| app.switch_to(id));
    let name = StoredValue::new(group.name.clone());
    let delete = move |()| {
        let question = Question::new(format!("Delete group “{}”?", name.get_value()), "Delete Group", move || {
            app.remove_workspace(id);
        });
        list.then(app, move |app| app.ask(question.text("Your files on disk will not be deleted.")));
    };
    let open_solo = move |app: App| app.open_in_solo_window(NewSolo { group: Some(id), ..Default::default() });
    view! {
        <button
            type="button"
            class="switcher-row group"
            class:current=is_current
            title="Drag onto a workspace to move it there"
            draggable="true"
            on:dragstart=move |event| {
                browser::carry(&event, &name.get_value());
                list.dragged.set(Some(id));
            }
            on:dragend=move |_| list.dragged.set(None)
            on:click=move |_| open()
            on:contextmenu=context_menu
        >
            <span class="group-sign" style:color=group.color.css()>
                {move || view! { <Icon glyph=if is_current() { Glyph::CheckCircle } else { Glyph::Group } /> }}
            </span>
            <span class="switcher-name"><strong>{group.name}</strong></span>
            <span class="switcher-count">{group.files.len()}</span>
        </button>
        <Menu at=menu>
            <MenuItem label="Open Group" press=move |()| open() />
            <MenuItem label="Open in New Window (Solo)" press=move |()| list.then(app, open_solo) />
            <MenuLine />
            <MenuItem label="Delete Group…" danger=true press=delete />
        </Menu>
    }
}
