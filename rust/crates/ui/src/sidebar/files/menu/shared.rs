//! Items that several of the menus have.

use crate::{
    browser,
    state::{Draft, use_app},
    widgets::{Glyph, MenuItem},
};
use leptos::prelude::*;
use model::{document::DocumentKind, file::FileOperation};

#[component]
pub fn NewItems(parent: String) -> impl IntoView {
    let app = use_app();
    let parent = StoredValue::new(parent);
    view! {
        <MenuItem label="New File…" glyph=Glyph::Document press=move |()| app.begin(Draft::NewFile { parent: parent.get_value() }) />
        <MenuItem label="New Folder" glyph=Glyph::FolderPlus press=move |()| app.begin(Draft::NewFolder { parent: parent.get_value() }) />
        <MenuItem label="New Markdown File" glyph=Glyph::FileMarkdown press=move |()| app.new_note_to_name(parent.get_value()) />
    }
}

#[component]
pub fn PasteItem(folder: String) -> impl IntoView {
    let app = use_app();
    let has_files = app.has_copied_files();
    let paste = move |()| app.paste_files(folder.clone());
    view! { <MenuItem label="Paste" glyph=Glyph::Clipboard disabled=Signal::derive(move || !has_files.get()) press=paste /> }
}

#[component]
pub fn RenameItems(path: String) -> impl IntoView {
    let app = use_app();
    let path = StoredValue::new(path);
    view! {
        <MenuItem label="Rename" glyph=Glyph::Pencil hint="F2" press=move |()| app.begin(Draft::Rename { path: path.get_value() }) />
        <MenuItem label="Duplicate" glyph=Glyph::Copy press=move |()| app.duplicate_files(vec![path.get_value()]) />
        <MenuItem label="Copy" glyph=Glyph::Copy press=move |()| app.copy_files(vec![path.get_value()]) />
    }
}

#[component]
pub fn PathItems(path: String) -> impl IntoView {
    let app = use_app();
    let path = StoredValue::new(path);
    let copy = move |is_relative: bool| move |()| app.copy_paths(&[path.get_value()], is_relative);
    view! {
        <MenuItem label="Copy Path" glyph=Glyph::Link press=copy(false) />
        <MenuItem label="Copy Relative Path" glyph=Glyph::Link press=copy(true) />
    }
}

/// "Reveal in Finder" of the macOS app. In a browser the files lie elsewhere and are downloaded instead.
#[component]
pub fn RevealItem(paths: Vec<String>) -> impl IntoView {
    let app = use_app();
    let paths = StoredValue::new(paths);
    if app.is_desktop() {
        let show = move |()| app.reveal(paths.get_value());
        return view! { <MenuItem label="Show in Files" glyph=Glyph::Folder press=show /> }.into_any();
    }
    let has_folder = paths.with_value(|paths| paths.iter().any(|path| DocumentKind::detect(path).is_none()));
    let download = move |()| {
        let Some(project) = app.project() else { return };
        paths.with_value(|paths| paths.iter().for_each(|path| browser::download(&project.download_url(path))));
    };
    (!has_folder).then(|| view! { <MenuItem label="Download" glyph=Glyph::Download press=download /> }).into_any()
}

/// The properties, as the file manager shows them.
#[component]
pub fn InfoItem(path: String) -> impl IntoView {
    let app = use_app();
    let show = move |()| app.show_info(vec![path.clone()]);
    app.is_desktop().then(|| view! { <MenuItem label="Get Info" glyph=Glyph::Info press=show /> })
}

#[component]
pub fn TrashItem(paths: Vec<String>) -> impl IntoView {
    let app = use_app();
    let label = match paths.len() {
        1 => "Move to Trash".to_owned(),
        count => format!("Move {count} Items to Trash"),
    };
    let trash = move |()| app.trash_files(paths.clone());
    view! { <MenuItem label glyph=Glyph::Trash hint="Del" danger=true press=trash /> }
}

impl crate::state::App {
    /// A new note, opened and ready to be named in the list.
    fn new_note_to_name(self, parent: String) {
        let operation = FileOperation::CreateNote { parent, name: "Untitled".into() };
        self.operate(operation, move |path| {
            let Some(path) = path else { return };
            self.open(&path);
            self.choose_files(vec![path.clone()]);
            self.begin(Draft::Rename { path });
        });
    }
}
