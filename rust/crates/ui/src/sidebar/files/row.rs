use super::{
    Tree,
    menu::MenuTarget,
    rows::{Entry, RowKind},
};
use crate::{
    browser,
    state::{Draft, use_app},
    steering::show_row,
    widgets::{Glyph, Icon, TagDot},
};
use leptos::{ev, html, prelude::*};
use model::file::{file_stem, parent_of};

#[component]
pub fn FileRow(entry: Entry, tree: Tree) -> impl IntoView {
    let app = use_app();
    let Entry { path, name, depth, kind } = entry;
    let is_folder = matches!(kind, RowKind::Folder { .. });
    // The card beside it says its full name.
    let file = (!is_folder).then(|| path.clone());
    let can_open = !matches!(kind, RowKind::File { can_open: false, .. });
    // Dropping on a file means its folder.
    let folder = StoredValue::new(if is_folder { path.clone() } else { parent_of(&path).to_owned() });
    let extension = name.rsplit_once('.').filter(|_| !is_folder).map(|(_, extension)| extension.to_lowercase());
    let shown = if is_folder { name.clone() } else { file_stem(&name).to_owned() };
    let path = StoredValue::new(path);
    let is_current = Memo::new(move |_| {
        app.session.with(|session| session.focused().is_some_and(|pane| path.with_value(|path| pane.path == *path)))
    });
    let is_chosen = Memo::new(move |_| app.chosen.with(|chosen| path.with_value(|path| chosen.has(path))));
    let element = NodeRef::<html::Li>::new();
    Effect::new(move || {
        let is_cursor = || app.chosen.with(|chosen| path.with_value(|path| chosen.cursor() == Some(path)));
        if app.steering.is_in_list.get()
            && is_chosen.get()
            && is_cursor()
            && let Some(element) = element.get()
        {
            show_row(&element);
        }
    });
    let press = move |event: ev::MouseEvent| {
        path.with_value(|path| app.choose_by_click(path, event.shift_key(), event.alt_key()));
        if event.shift_key() || event.alt_key() {
            return;
        }
        if !can_open {
            return app.tell("Preview++ can’t open this file type");
        }
        if is_folder {
            app.session.update(|session| session.sidebar.toggle_folder(&path.get_value()));
            // Vim's keys carry on from the folder that was clicked.
            if app.settings.with_untracked(|settings| settings.notes.vim) {
                app.enter_list();
            }
        } else if event.ctrl_key() || event.meta_key() {
            app.open(&path.get_value());
        } else {
            app.open_here(&path.get_value());
        }
    };
    // The middle button opens a tab, as in browsers.
    let press_middle = move |event: ev::MouseEvent| {
        if event.button() == 1 && !is_folder && can_open {
            event.prevent_default();
            app.open(&path.get_value());
        }
    };
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        event.stop_propagation();
        let mut about = path.with_value(|path| app.chosen_with(path));
        tree.target.set(match (about.len(), is_folder) {
            (1, true) => MenuTarget::Folder(about.remove(0)),
            (1, false) => MenuTarget::File(about.remove(0)),
            _ => MenuTarget::Several(about),
        });
        tree.menu.set(Some(browser::pointer(&event)));
    };
    let on_key = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "F2" => app.begin(Draft::Rename { path: path.get_value() }),
        "Delete" => app.trash_files(path.with_value(|path| app.chosen_with(path))),
        _ => {}
    };
    let is_target =
        move || is_folder && tree.drop_folder.with(|dropping| path.with_value(|path| dropping.as_ref() == Some(path)));
    let (arrow, is_open) = match kind {
        RowKind::Folder { is_open } => {
            (Some(if is_open { Glyph::ChevronDown } else { Glyph::ChevronRight }), Some(is_open.to_string()))
        }
        RowKind::File { .. } => (None, None),
    };
    view! {
        <li
            class="file-row"
            class:current=is_current
            class:chosen=is_chosen
            class:foreign=!can_open
            node_ref=element
            class:drop-target=is_target
            style:--depth=depth.to_string()
            draggable="true"
            on:dragstart=move |event| {
                browser::carry(&event, &format!("[[{}]]", path.get_value()));
                if app.is_desktop()
                    && let Some(place) = untrack(|| app.current_workspace())
                {
                    path.with_value(|path| browser::carry_file(&event, &place.absolute(path)));
                }
                tree.dragged.set(Some(path.get_value()));
            }
            on:dragend=move |_| tree.dragged.set(None)
            on:dragover=move |event: ev::DragEvent| {
                event.prevent_default();
                event.stop_propagation();
                tree.drop_folder.set(Some(folder.get_value()));
            }
            on:contextmenu=context_menu
        >
            <button type="button" data-file=file aria-expanded=is_open on:click=press on:auxclick=press_middle on:keydown=on_key>
                <span class="file-arrow">{arrow.map(|glyph| view! { <Icon glyph=glyph /> })}</span>
                <span class="file-name">{shown}</span>
                {match kind {
                    RowKind::File { tag: Some(tag), .. } => Some(view! { <TagDot tag /> }),
                    _ => None,
                }}
                {extension.map(|extension| view! { <span class="badge">{extension}</span> })}
            </button>
        </li>
    }
}
