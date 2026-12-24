//! What a right click on a page offers (Swift: InteractivePDFView.menu(for:)).

use super::{actions::PictureChange, tools::Tool, viewer::Viewer};
use crate::{
    browser::{closest, pointer},
    commands::{Command, CommandItem},
    widgets::{Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{ask::AskSite, pdf::AnnotationShape, session::PdfLayout};

/// What was clicked.
#[derive(Clone, Copy, PartialEq)]
enum Clicked {
    Page,
    Note,
    Picture,
}

#[derive(Clone, Copy)]
pub struct PageMenu {
    at: PopupAt,
    clicked: RwSignal<Clicked>,
}

impl PageMenu {
    pub fn new() -> Self {
        Self { at: PopupAt::new(None), clicked: RwSignal::new(Clicked::Page) }
    }

    pub fn open(self, viewer: Viewer, event: ev::MouseEvent) {
        if closest(event.target(), "textarea, input, .floating").is_some() {
            return;
        }
        event.prevent_default();
        let (x, y) = viewer.position(&event);
        let hit = viewer.layout.with_untracked(|layout| layout.hit(x, y));
        let hit = hit.and_then(|(page, point)| viewer.annotation_at(page, point));
        let clicked = match hit.as_ref().map(|hit| &hit.shape) {
            Some(AnnotationShape::Note { .. }) => Clicked::Note,
            Some(AnnotationShape::Picture { .. }) if !viewer.document.is_locked() => Clicked::Picture,
            _ => Clicked::Page,
        };
        if let Some(hit) = hit.filter(|_| clicked != Clicked::Page) {
            viewer.finish_editing(false);
            viewer.select_only(hit.id);
        }
        self.clicked.set(clicked);
        self.at.set(Some(pointer(&event)));
    }
}

#[component]
pub fn PageContextMenu(viewer: Viewer, menu: PageMenu) -> impl IntoView {
    let entries = move || match menu.clicked.get_untracked() {
        Clicked::Page => view! { <WordItems viewer /> <ViewItems /> }.into_any(),
        Clicked::Note => view! { <NoteItems viewer /> }.into_any(),
        Clicked::Picture => view! { <ViewItems /> <PictureItems viewer /> }.into_any(),
    };
    view! {
        <Menu at=menu.at>
            {entries}
            <MenuLine />
            <CommandItem command=Command::FitWidth title="Fit Page to Width" />
            <CommandItem command=Command::FitHeight title="Fit Page to Height" />
        </Menu>
    }
}

#[component]
fn WordItems(viewer: Viewer) -> impl IntoView {
    let app = viewer.app;
    let has_words = untrack(|| !viewer.selected_text().is_empty());
    has_words.then(|| {
        let sites = AskSite::ALL.map(Command::Ask).into_iter().filter(|ask| untrack(|| ask.is_offered(app)));
        view! {
            <CommandItem command=Command::CopyWithSource title="Copy with Source" />
            {sites.map(|command| view! { <CommandItem command /> }).collect_view()}
            <MenuItem label="Copy" hint="Ctrl+C" press=move |()| viewer.copy_selection() />
            <MenuLine />
        }
    })
}

#[component]
fn ViewItems() -> impl IntoView {
    view! {
        <CommandItem command=Command::ZoomIn />
        <CommandItem command=Command::ZoomOut />
        <CommandItem command=Command::ActualSize />
        <MenuLine />
        {PdfLayout::ALL.map(|layout| view! { <CommandItem command=Command::ViewMode(layout) /> }).collect_view()}
        <MenuLine />
        <CommandItem command=Command::NextPage title="Next Page" />
        <CommandItem command=Command::PreviousPage title="Previous Page" />
    }
}

#[component]
fn NoteItems(viewer: Viewer) -> impl IntoView {
    let is_locked = viewer.document.is_locked();
    let can_edit = !is_locked && matches!(viewer.tool.get_untracked(), None | Some(Tool::Note));
    view! {
        <MenuItem label="Edit Sticky Note" disabled=!can_edit press=move |()| viewer.edit_selected() />
        <MenuItem label="Delete Sticky Note" disabled=is_locked press=move |()| viewer.delete_selected() />
    }
}

#[component]
fn PictureItems(viewer: Viewer) -> impl IntoView {
    let picture = untrack(|| viewer.selected_picture());
    let is_cropped = picture
        .is_some_and(|picture| matches!(picture.shape, AnnotationShape::Picture { place, .. } if place.is_cropped()));
    let change = move |change| move |()| viewer.change_picture(change);
    view! {
        <MenuLine />
        <MenuItem label="Crop Image" press=change(PictureChange::Crop) />
        <MenuItem label="Reset Crop" disabled=!is_cropped press=change(PictureChange::ResetCrop) />
        <MenuLine />
        <CommandItem command=Command::RotatePictureLeft />
        <CommandItem command=Command::RotatePictureRight />
        <MenuLine />
        <MenuItem label="Delete Image" danger=true press=change(PictureChange::Delete) />
    }
}
