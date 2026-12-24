//! One page: its picture and what lies on top of it.
//!
//! * `picture` comes from the server and has everything that is saved.
//! * `drawings` adds what the picture lacks: new annotations, and those that are being changed.
//! * `frames` shows what is selected, `crop` which part of a picture will be visible.
//! * `words` marks selected and found words, `links` leads to other pages.

mod crop;
mod drawings;
mod frames;
mod links;
mod picture;
mod words;

use super::{
    note::NoteEditor,
    selection_bar::{AnnotationBar, SelectionBar},
    text_box::BoxEditor,
    viewer::Viewer,
};
use crop::CropView;
use drawings::{Boxes, Drawings, Highlights};
use frames::Frames;
use leptos::prelude::*;
use links::PageLinks;
use model::pdf::{AnnotationShape, Rect};
use picture::PagePicture;
use words::{MarkedWords, PageText};

#[component]
pub fn PageView(index: usize, viewer: Viewer) -> impl IntoView {
    let document = viewer.document;
    let placed = Memo::new(move |_| viewer.layout.with(|layout| layout.placed(index).copied()));
    let scale = Memo::new(move |_| viewer.layout.with(|layout| layout.scale));
    // Runs again when a new version makes the old text worthless.
    Effect::new(move || {
        if document.info.with(Option::is_some) && !document.texts.with(|texts| texts.contains_key(&index)) {
            document.read_page(index);
        }
    });
    let position = move || {
        placed.get().map(|page| {
            format!("left: {}px; top: {}px; width: {}px; height: {}px", page.x, page.y, page.width, page.height)
        })
    };
    let size = Memo::new(move |_| document.page_size(index));
    let view_box = move || size.get().map(|(width, height)| format!("0 0 {width} {height}"));
    // Annotations that the picture on the screen does not have.
    let lacking = RwSignal::new(Vec::new());
    let drawn = Memo::new(move |_| viewer.drawn_here(index, &lacking.get()));
    view! {
        <div class="page" class:dark=move || viewer.has_dark_pages() style=position>
            <PagePicture index viewer scale lacking />
            <svg class="page-overlay marker" viewBox=view_box>
                <Highlights drawn viewer />
                <MarkedWords index viewer />
            </svg>
            <svg class="page-overlay" viewBox=view_box>
                <Drawings drawn index viewer />
            </svg>
            <Boxes drawn viewer scale />
            <svg class="page-overlay" viewBox=view_box>
                <CropView index viewer scale />
                <Frames index viewer scale />
            </svg>
            <PageLinks index viewer scale />
            <PageText index viewer />
            <Editor index viewer scale />
            <SelectionBar index viewer scale />
            <AnnotationBar index viewer scale />
        </div>
    }
}

/// Shows the editor on the page it belongs to. Another text gets another editor.
#[component]
fn Editor(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let session = Memo::new(move |_| {
        viewer.editing.with(|editing| {
            let editing = editing.as_ref().filter(|editing| editing.draft.page == index)?;
            Some((editing.session, matches!(editing.draft.shape, AnnotationShape::Note { .. })))
        })
    });
    move || {
        Some(match session.get()? {
            (_, true) => view! { <NoteEditor viewer scale /> }.into_any(),
            (_, false) => view! { <BoxEditor viewer scale /> }.into_any(),
        })
    }
}

/// A plain rectangle, coloured by its class unless `fill` is given.
#[component]
pub fn Area(bounds: Rect, #[prop(into)] class: String, #[prop(optional, into)] fill: Option<String>) -> impl IntoView {
    view! { <rect class=class x=bounds.x y=bounds.y width=bounds.width height=bounds.height fill=fill /> }
}
