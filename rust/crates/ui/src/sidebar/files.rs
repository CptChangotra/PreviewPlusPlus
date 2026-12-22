use super::{
    file_menu::{FileMenu, MenuTarget},
    file_rows::{Row, RowKind, rows},
};
use crate::{
    browser,
    state::use_app,
    widgets::{Glyph, Icon, IconButton, PopupAt},
};
use leptos::{ev, html, prelude::*};
use model::{
    document::{DocumentKind, StatusTag},
    file::{FileOperation, parent_of},
};

#[component]
pub fn Files() -> impl IntoView {
    let app = use_app();
    let expanded = Memo::new(move |_| app.session.with(|session| session.sidebar.expanded_folders.clone()));
    let rows = Memo::new(move |_| app.tree.with(|tree| expanded.with(|expanded| rows(tree, expanded))));
    let menu = PopupAt::new(None);
    let target = RwSignal::new(None::<MenuTarget>);
    let dragged = RwSignal::new(None::<String>);
    let drop_folder = RwSignal::new(None::<String>);
    let chooser = NodeRef::<html::Input>::new();
    let upload = move |_| {
        if let Some(field) = chooser.get_untracked() {
            app.upload(String::new(), file_list(field.files()), |_| {});
            field.set_value("");
        }
    };
    // Files dropped below the last row go to the top folder.
    let drop_here = move |event: ev::DragEvent| {
        event.prevent_default();
        let folder = drop_folder.get_untracked().unwrap_or_default();
        drop_folder.set(None);
        let files = file_list(event.data_transfer().and_then(|data| data.files()));
        if !files.is_empty() {
            app.upload(folder, files, |_| {});
        } else if let Some(path) = dragged.get_untracked() {
            dragged.set(None);
            if parent_of(&path) != folder {
                app.operate(FileOperation::Move { path, folder }, |_| {});
            }
        }
    };
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        target.set(None);
        menu.set(Some((f64::from(event.client_x()), f64::from(event.client_y()))));
    };
    view! {
        <div class="panel-bar" hidden=move || app.is_solo()>
            <IconButton glyph=Glyph::Note label="New note (Alt+N)" press=move |_| app.ask_new_note(String::new()) />
            <IconButton glyph=Glyph::Folder label="New folder" press=move |_| app.ask_new_folder(String::new()) />
            <IconButton glyph=Glyph::Plus label="Add files from this computer" press=move |_| if let Some(chooser) = chooser.get_untracked() { chooser.click() } />
            <input type="file" multiple hidden node_ref=chooser on:change=upload />
        </div>
        <Show when=move || app.is_solo()>
            <div class="panel-hint">
                <p>"This file was opened on its own."</p>
                <button type="button" on:click=move |_| app.open_whole_folder()>"Open its folder"</button>
            </div>
        </Show>
        <ul
            class="file-tree"
            class:drop-target=move || drop_folder.with(|folder| folder.as_deref() == Some(""))
            on:contextmenu=context_menu
            on:dragover=move |event| {
                event.prevent_default();
                drop_folder.set(Some(String::new()));
            }
            on:dragleave=move |_| drop_folder.set(None)
            on:drop=drop_here
        >
            <For each=move || rows.get() key=Row::clone let(row)>
                <FileRow row menu target dragged drop_folder />
            </For>
        </ul>
        <Show when=move || rows.with(Vec::is_empty) && !app.is_solo()>
            <p class="panel-hint">"No documents yet. Drop PDFs, notes, books or pictures here."</p>
        </Show>
        <FileMenu at=menu target />
    }
}

fn file_list(files: Option<web_sys::FileList>) -> Vec<web_sys::File> {
    files.map(|files| (0..files.length()).filter_map(|index| files.get(index)).collect()).unwrap_or_default()
}

const fn glyph(kind: DocumentKind) -> Glyph {
    match kind {
        DocumentKind::Pdf | DocumentKind::Text | DocumentKind::Json => Glyph::Document,
        DocumentKind::Markdown => Glyph::Note,
        DocumentKind::Epub => Glyph::Book,
        DocumentKind::Image => Glyph::Picture,
        DocumentKind::Graph => Glyph::Graph,
    }
}

#[component]
fn FileRow(
    row: Row,
    menu: PopupAt,
    target: RwSignal<Option<MenuTarget>>,
    dragged: RwSignal<Option<String>>,
    drop_folder: RwSignal<Option<String>>,
) -> impl IntoView {
    let app = use_app();
    let path = StoredValue::new(row.path.clone());
    let kind = row.kind;
    let is_folder = matches!(kind, RowKind::Folder { .. });
    let is_current = Memo::new(move |_| {
        app.session.with(|session| session.focused().is_some_and(|pane| path.with_value(|path| pane.path == *path)))
    });
    // Dropping on a file means its folder.
    let folder = StoredValue::new(if is_folder { row.path.clone() } else { parent_of(&row.path).to_owned() });
    let press = move |event: ev::MouseEvent| {
        let path = path.get_value();
        if is_folder {
            app.session.update(|session| {
                let expanded = &mut session.sidebar.expanded_folders;
                match expanded.iter().position(|known| *known == path) {
                    Some(index) => drop(expanded.remove(index)),
                    None => expanded.push(path),
                }
            });
        } else if event.ctrl_key() || event.meta_key() {
            app.open_beside(&path);
        } else {
            app.open(&path);
        }
    };
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        event.stop_propagation();
        let tag = match kind {
            RowKind::File { tag, .. } => tag,
            RowKind::Folder { .. } => None,
        };
        target.set(Some(MenuTarget { path: path.get_value(), is_folder, tag }));
        menu.set(Some((f64::from(event.client_x()), f64::from(event.client_y()))));
    };
    let on_key = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "F2" => app.ask_rename(path.get_value()),
        "Delete" => app.ask_trash(path.get_value()),
        _ => {}
    };
    view! {
        <li
            class="file-row"
            class:current=is_current
            class:drop-target=move || is_folder && drop_folder.with(|dropping| path.with_value(|path| dropping.as_ref() == Some(path)))
            style:--depth=row.depth.to_string()
            draggable="true"
            on:dragstart=move |event| {
                browser::carry(&event, &format!("[[{}]]", path.get_value()));
                dragged.set(Some(path.get_value()));
            }
            on:dragend=move |_| dragged.set(None)
            on:dragover=move |event: ev::DragEvent| {
                event.prevent_default();
                event.stop_propagation();
                drop_folder.set(Some(folder.get_value()));
            }
            on:contextmenu=context_menu
        >
            <button type="button" title=row.path.clone() aria-expanded=match kind {
                RowKind::Folder { is_open } => Some(is_open.to_string()),
                RowKind::File { .. } => None,
            } on:click=press on:keydown=on_key>
                <span class="file-arrow">
                    {match kind {
                        RowKind::Folder { is_open } => Some(view! { <Icon glyph=if is_open { Glyph::ChevronDown } else { Glyph::ChevronRight } /> }),
                        RowKind::File { .. } => None,
                    }}
                </span>
                <Icon glyph=match kind {
                    RowKind::Folder { .. } => Glyph::Folder,
                    RowKind::File { kind, .. } => glyph(kind),
                } />
                <span class="file-name">{row.name}</span>
                {match kind {
                    RowKind::File { tag: Some(tag), .. } => Some(view! { <StatusDot tag /> }),
                    _ => None,
                }}
            </button>
        </li>
    }
}

#[component]
fn StatusDot(tag: StatusTag) -> impl IntoView {
    let class = match tag {
        StatusTag::Todo => "status todo",
        StatusTag::Doing => "status doing",
        StatusTag::Done => "status done",
    };
    view! { <span class=class title=tag.label()>{tag.label()}</span> }
}
