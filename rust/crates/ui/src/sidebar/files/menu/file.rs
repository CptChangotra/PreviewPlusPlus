use super::shared::{InfoItem, PathItems, RenameItems, RevealItem, TrashItem};
use crate::{
    commands::{Command, FloatItem, TagMenu},
    state::use_app,
    widgets::{Glyph, MenuItem, MenuLine, SubMenu},
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    document::DocumentKind,
    file::OtherApp,
    session::{MarkdownMode, SidebarPanel},
};

#[component]
pub fn FileItems(path: String) -> impl IntoView {
    let app = use_app();
    let can_open = DocumentKind::detect(&path).is_some();
    let path = StoredValue::new(path);
    let opening = move || {
        view! {
            <MenuItem label="Open" glyph=Glyph::Document press=move |()| app.open_here(&path.get_value()) />
            <MenuItem label="Open in New Tab" glyph=Glyph::Copy hint="Ctrl+Click" press=move |()| app.open(&path.get_value()) />
            <MenuItem label="Open in Split Pane" glyph=Glyph::Split press=move |()| app.open_beside(&path.get_value()) />
            <FloatItem path=path.get_value() />
            <MenuItem label="Open in New Window (Solo)" glyph=Glyph::WindowPlus press=move |()| app.open_path_in_window(&path.get_value(), false) />
        }
    };
    view! {
        {can_open.then(opening)}
        <OpenWith path=path.get_value() />
        <ViewItems path=path.get_value() />
        <ListItems path=path.get_value() />
        <MenuLine />
        <TagMenu path=path.get_value() />
        <MenuLine />
        <RenameItems path=path.get_value() />
        <PathItems path=path.get_value() />
        <RevealItem paths=vec![path.get_value()] />
        <InfoItem path=path.get_value() />
        <MenuLine />
        <TrashItem paths=vec![path.get_value()] />
    }
}

/// The other programs that can open the file, the usual one first.
#[component]
fn OpenWith(path: String) -> impl IntoView {
    let app = use_app();
    if !app.is_desktop() {
        return ().into_any();
    }
    let path = StoredValue::new(path);
    let apps = RwSignal::new(Vec::<OtherApp>::new());
    if let Some(project) = app.project() {
        spawn_local(async move {
            if let Ok(found) = project.apps(&path.get_value()).await {
                apps.try_set(found);
            }
        });
    }
    let item = move |other: OtherApp| {
        let label = if other.is_default { format!("{} (Default)", other.name) } else { other.name };
        view! { <MenuItem label press=move |()| app.open_with_app(path.get_value(), other.id.clone()) /> }
    };
    let items = move || {
        let apps = apps.get();
        if apps.is_empty() {
            return view! { <MenuItem label="No Apps Found" disabled=true press=|()| {} /> }.into_any();
        }
        apps.into_iter().map(item).collect_view().into_any()
    };
    view! { <SubMenu label="Open With" glyph=Glyph::WindowPlus>{items}</SubMenu> }.into_any()
}

/// What the document can do while it is open.
#[component]
fn ViewItems(path: String) -> impl IntoView {
    let app = use_app();
    let pane = app.session.with_untracked(|session| session.panes().find(|pane| pane.path == path).cloned());
    let Some(pane) = pane else { return ().into_any() };
    let switch = move |mode: MarkdownMode| move |()| app.update_view(pane.id, |view| view.markdown_mode = mode);
    let contents = move |()| {
        app.open(&path);
        Command::Space(SidebarPanel::Sections).run(app);
    };
    match (pane.kind, pane.view.markdown_mode) {
        (DocumentKind::Markdown, MarkdownMode::Read) => {
            view! { <MenuLine /> <MenuItem label="Switch to Edit View" glyph=Glyph::Pencil press=switch(MarkdownMode::Edit) /> }.into_any()
        }
        (DocumentKind::Markdown, MarkdownMode::Edit) => {
            view! { <MenuLine /> <MenuItem label="Switch to Read Only" glyph=Glyph::Eye press=switch(MarkdownMode::Read) /> }.into_any()
        }
        (DocumentKind::Epub, _) => {
            view! { <MenuLine /> <MenuItem label="Show Table of Contents" glyph=Glyph::List press=contents /> }
                .into_any()
        }
        _ => ().into_any(),
    }
}

/// Whether the file is on the list of a group, or on that of a workspace it does not lie in.
#[component]
fn ListItems(path: String) -> impl IntoView {
    let app = use_app();
    let is_group = untrack(|| app.current_group()).is_some();
    let is_listed = untrack(|| app.current_workspace()).is_some_and(|place| place.files.contains(&path));
    let groups = untrack(|| app.groups_by_name());
    if !is_listed && groups.is_empty() {
        return ().into_any();
    }
    let path = StoredValue::new(path);
    let remove = move |()| app.unlist(path.get_value());
    let add = move || {
        let groups = groups.clone();
        view! {
            <SubMenu label="Add to Group" glyph=Glyph::Group>
                {groups.iter().map(|group| {
                    let id = group.id;
                    let label = untrack(|| app.header_title(group));
                    view! { <MenuItem label press=move |()| app.add_to_group(id, &path.get_value()) /> }
                }).collect_view()}
            </SubMenu>
        }
    };
    view! {
        <MenuLine />
        {(is_listed && !is_group).then(|| view! { <MenuItem label="Remove External File from Workspace" glyph=Glyph::Minus press=remove /> })}
        {is_group.then(|| view! { <MenuItem label="Remove from Group" glyph=Glyph::Minus press=remove /> })}
        {(!is_group).then(add)}
    }
    .into_any()
}

/// The menu of all chosen files and folders at once.
#[component]
pub fn SeveralItems(paths: Vec<String>) -> impl IntoView {
    let app = use_app();
    let count = paths.len();
    let documents: Vec<String> = paths.iter().filter(|path| DocumentKind::detect(path).is_some()).cloned().collect();
    let open_label = match documents.len() {
        1 => "Open 1 File".to_owned(),
        count => format!("Open {count} Files"),
    };
    let has_documents = !documents.is_empty();
    let open = move |()| documents.iter().for_each(|path| app.open(path));
    let paths = StoredValue::new(paths);
    view! {
        {has_documents.then(|| view! { <MenuItem label=open_label glyph=Glyph::Document press=open /> <MenuLine /> })}
        <MenuItem label=format!("Duplicate {count} Items") glyph=Glyph::Copy press=move |()| app.duplicate_files(paths.get_value()) />
        <MenuItem label=format!("Copy {count} Items") glyph=Glyph::Copy press=move |()| app.copy_files(paths.get_value()) />
        <MenuItem label="Copy Paths" glyph=Glyph::Link press=move |()| app.copy_paths(&paths.get_value(), false) />
        <RevealItem paths=paths.get_value() />
        <MenuLine />
        <TrashItem paths=paths.get_value() />
    }
}
