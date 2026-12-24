//! The files of the workspace (Swift: LeftSidebarView.swift, SidebarFileTreeRows.swift).

mod draft;
mod menu;
mod row;
mod rows;
mod walking;

use super::{SpaceEmpty, SpaceHeader};
use crate::{
    browser,
    commands::{Command, CommandButton},
    state::{Draft, use_app},
    steering::use_list,
    widgets::{Glyph, IconButton, PopupAt},
};
use draft::NameField;
use leptos::{ev, prelude::*};
use menu::{FileMenu, MenuTarget};
use model::{
    document::StatusTag,
    file::{FileOperation, file_name, parent_of},
    workspace::SOLO,
};
use row::FileRow;
use rows::{Row, rows};

/// What the rows of the tree share.
#[derive(Clone, Copy)]
struct Tree {
    menu: PopupAt,
    target: RwSignal<MenuTarget>,
    /// The path of the row in motion.
    dragged: RwSignal<Option<String>>,
    /// The folder below the pointer.
    drop_folder: RwSignal<Option<String>>,
}

#[component]
pub fn Files() -> impl IntoView {
    let app = use_app();
    let is_group = Memo::new(move |_| app.current_group().is_some());
    let has_folder = Memo::new(move |_| app.current_workspace().is_some_and(|place| place.has_folder()));
    // A Solo window that began as a group lists its files as well.
    let has_list =
        move || is_group.get() || has_folder.get() || app.current_workspace().is_some_and(|place| place.name != SOLO);
    let title = Signal::derive(move || match app.current_workspace() {
        Some(place) if place.has_folder() => file_name(place.root.trim_end_matches('/')).to_owned(),
        Some(place) if place.name != SOLO => place.name,
        _ => "Files".to_owned(),
    });
    let new_folder = move |_| app.begin(Draft::NewFolder { parent: String::new() });
    view! {
        <SpaceHeader title>
            <Show when=move || is_group.get()>
                <CommandButton command=Command::OpenFile glyph=Glyph::Plus title="Add File to Group" />
                <CommandButton command=Command::ExitGroup glyph=Glyph::Undo title="Exit Group" />
            </Show>
            <Show when=move || has_folder.get()>
                <CommandButton command=Command::GraphView glyph=Glyph::Graph title="Graph View" />
            </Show>
            <Show when=move || !is_group.get() && has_folder.get()>
                <CommandButton command=Command::NewGroup glyph=Glyph::Group title="New Group" />
            </Show>
            <Show when=has_list>
                <CommandButton command=Command::NewDocument glyph=Glyph::Compose title="New Document (.md or .pdf)" />
            </Show>
            <Show when=move || has_folder.get()>
                <IconButton glyph=Glyph::FolderPlus label="New Folder" press=new_folder />
            </Show>
        </SpaceHeader>
        <Show when=has_list fallback=|| view! { <NoFolder /> }>
            <TagFilter />
            <div class="space-line"></div>
            <FileTree />
        </Show>
    }
}

#[component]
fn NoFolder() -> impl IntoView {
    let app = use_app();
    view! {
        <SpaceEmpty glyph=Glyph::FolderPlus title="No Workspace Folder Linked" text="Link a folder to see its files here.">
            <button type="button" on:click=move |_| Command::OpenWorkspace.run(app)>"Open Workspace Folder…"</button>
        </SpaceEmpty>
    }
}

/// All | Todo | Doing | Done
#[component]
fn TagFilter() -> impl IntoView {
    let app = use_app();
    let current = Memo::new(move |_| app.session.with(|session| session.sidebar.tag_filter));
    let chip = move |tag: Option<StatusTag>| {
        let color = match tag {
            None => "var(--tint)",
            Some(StatusTag::Todo) => "var(--todo)",
            Some(StatusTag::Doing) => "var(--doing)",
            Some(StatusTag::Done) => "var(--done)",
        };
        view! {
            <button
                type="button"
                class:active=move || current.get() == tag
                style:--chip=color
                aria-pressed=move || (current.get() == tag).to_string()
                on:click=move |_| app.session.update(|session| session.sidebar.tag_filter = tag)
            >
                {tag.map_or("All", StatusTag::label)}
            </button>
        }
    };
    let options = [None].into_iter().chain(StatusTag::ALL.map(Some));
    view! { <div class="tag-filter" role="group" aria-label="Filter by tag">{options.map(chip).collect_view()}</div> }
}

#[component]
fn FileTree() -> impl IntoView {
    let app = use_app();
    let view = Memo::new(move |_| {
        app.session.with(|session| (session.sidebar.expanded_folders.clone(), session.sidebar.tag_filter))
    });
    let rows = Memo::new(move |_| {
        app.tree.with(|tree| view.with(|(expanded, tag)| rows(tree, expanded, *tag, app.draft.get().as_ref())))
    });
    use_list(app.steering, move |key| app.walk_through_files(key));
    let tree = Tree {
        menu: PopupAt::new(None),
        target: RwSignal::new(MenuTarget::Workspace),
        dragged: RwSignal::new(None),
        drop_folder: RwSignal::new(None),
    };
    // Files dropped below the last row go to the top folder.
    let drop_here = move |event: ev::DragEvent| {
        event.prevent_default();
        let folder = tree.drop_folder.get_untracked().filter(|folder| !folder.is_empty());
        let folder = folder.unwrap_or_else(|| untrack(|| app.top_folder()));
        tree.drop_folder.set(None);
        let files = browser::files_of(event.data_transfer().and_then(|data| data.files()));
        if !files.is_empty() {
            app.receive(folder, files);
        } else if let Some(path) = tree.dragged.get_untracked() {
            tree.dragged.set(None);
            // The files of a group lie wherever they are.
            if parent_of(&path) != folder && untrack(|| app.current_group()).is_none() {
                app.operate(FileOperation::Move { path, folder }, |_| {});
            }
        }
    };
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        tree.target.set(MenuTarget::Workspace);
        tree.menu.set(Some(browser::pointer(&event)));
    };
    let is_empty = move || rows.with(Vec::is_empty);
    let empty = move || {
        if view.with(|(_, tag)| tag.is_some()) {
            view! { <SpaceEmpty glyph=Glyph::Folder title="No Matching Files" text="Try another tag, or tag a file from its menu." /> }
        } else if app.current_group().is_some() {
            view! { <SpaceEmpty glyph=Glyph::Stack title="Empty Group" text="Drop files here to add them to this group." /> }
        } else {
            view! { <SpaceEmpty glyph=Glyph::Folder title="Empty Folder" text="Drop files here to copy them into this folder." /> }
        }
    };
    view! {
        <div class="space-scroll">
            <ul
                class="file-tree"
                class:drop-target=move || tree.drop_folder.with(|folder| folder.as_deref() == Some(""))
                on:contextmenu=context_menu
                on:click=move |event: ev::MouseEvent| {
                    // Beside the names, a click means none of them.
                    if event.target() == event.current_target() {
                        app.choose_files(Vec::new());
                    }
                }
                on:dragover=move |event| {
                    event.prevent_default();
                    tree.drop_folder.set(Some(String::new()));
                }
                on:dragleave=move |_| tree.drop_folder.set(None)
                on:drop=drop_here
            >
                <For each=move || rows.get() key=Row::clone let(row)>
                    {match row {
                        Row::Draft { depth, value, hint } => view! { <NameField depth value hint /> }.into_any(),
                        Row::Entry(entry) => view! { <FileRow entry tree /> }.into_any(),
                    }}
                </For>
                <Show when=is_empty>{empty}</Show>
            </ul>
        </div>
        <FileMenu at=tree.menu target=tree.target />
    }
}
