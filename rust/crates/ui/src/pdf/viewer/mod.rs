//! One view of a PDF.
//!
//! * `place` is the part of the document that shows, `zoom` how large it is.
//! * `selected` is what was picked: words, annotations.
//! * `unsaved` is what is in motion or being written and not in the document yet.

mod place;
mod selected;
mod unsaved;
mod zoom;

pub use unsaved::{Cropping, Draft, Editing, Motion};

use super::{
    actions::LoosePicture,
    document::PdfDocument,
    geometry::{
        layout::{Anchor, BELOW_PILLS, Layout},
        selection::Selection,
        snapping::Guides,
    },
    pointer::{Gesture, Hover},
    tools::Tool,
};
use crate::{
    browser::use_size,
    find::Find,
    state::{App, Stake},
};
use leptos::{html, prelude::*};
use model::{
    file::file_name,
    pdf::{InkColor, PageMatch, Point, RedactionMark},
    session::ViewState,
};
use uuid::Uuid;

#[derive(Clone, Copy)]
pub struct Viewer {
    pub app: App,
    pub pane: Uuid,
    pub document: PdfDocument,
    pub view: Memo<ViewState>,

    pub container: NodeRef<html::Div>,
    pub size: Signal<(f64, f64)>,
    pub scroll: RwSignal<f64>,
    pub layout: Memo<Layout>,
    anchor: StoredValue<Anchor>,

    pub tool: RwSignal<Option<Tool>>,
    pub color: RwSignal<InkColor>,
    /// A chosen picture or signature that waits for its place.
    pub picture: RwSignal<Option<LoosePicture>>,
    /// Selected words.
    pub selection: RwSignal<Option<Selection>>,
    /// The ids of the selected annotations. Only text boxes can be more than one.
    pub selected: RwSignal<Vec<String>>,

    pub gesture: StoredValue<Option<Gesture>>,
    pub hover: RwSignal<Hover>,
    /// Annotations that are being moved, reshaped or restyled, and the one being drawn.
    pub drafts: RwSignal<Vec<Draft>>,
    pub guides: RwSignal<Option<Guides>>,
    /// What is happening to the drafts, if it shows in the frame around them.
    pub motion: RwSignal<Option<Motion>>,
    pub cropping: RwSignal<Option<Cropping>>,
    /// The line being drawn, and its page.
    pub ink: RwSignal<Option<(usize, Vec<Point>)>>,
    pub editing: RwSignal<Option<Editing>>,
    /// Tells that a colour was changed because of another one.
    pub color_notice: RwSignal<Option<&'static str>>,
    /// Areas to redact, and the one being drawn.
    pub marks: RwSignal<Vec<RedactionMark>>,
    pub mark_draft: RwSignal<Option<RedactionMark>>,
    /// Whether a redacted copy is being written.
    pub is_redacting: RwSignal<bool>,

    pub find: Find,
    /// Where the words are that were searched for.
    pub matches: RwSignal<Vec<PageMatch>>,
    /// The page and the number on it of a match that is to be shown as soon as it is found.
    pub(super) goal: StoredValue<Option<(usize, usize)>>,
}

/// A page that floats or is in full screen uses the whole window. Its controls only show while
/// the pointer is there.
fn start_of_pages(app: App) -> f64 {
    if app.is_floating() || app.is_full_screen() { 0.0 } else { BELOW_PILLS }
}

impl Viewer {
    pub fn new(app: App, pane: Uuid, document: PdfDocument) -> Self {
        let container = NodeRef::new();
        let size = use_size(container);
        let view = Memo::new(move |_| app.pane(pane).map(|pane| pane.view).unwrap_or_default());
        let mode = Memo::new(move |_| view.with(|view| (view.pdf_layout, view.zoom.unwrap_or_default())));
        let layout = Memo::new(move |_| {
            let (layout, zoom) = mode.get();
            // Scrolling changes the page all the time, and only this layout depends on it.
            let page = if layout.is_continuous() { 0 } else { view.with(|view| view.page) };
            document.info.with(|info| {
                info.as_ref()
                    .map(|info| Layout::new(&info.pages, layout, zoom, size.get(), start_of_pages(app), page))
                    .unwrap_or_default()
            })
        });
        let start = Anchor { page: view.with_untracked(|view| view.page), fraction: 0.0 };
        let viewer = Self {
            app,
            pane,
            document,
            view,
            container,
            size,
            scroll: RwSignal::new(0.0),
            layout,
            anchor: StoredValue::new(start),
            tool: RwSignal::new(None),
            color: app.ink_color,
            picture: RwSignal::new(None),
            selection: RwSignal::new(None),
            selected: RwSignal::new(Vec::new()),
            gesture: StoredValue::new(None),
            hover: RwSignal::new(Hover::default()),
            drafts: RwSignal::new(Vec::new()),
            guides: RwSignal::new(None),
            motion: RwSignal::new(None),
            cropping: RwSignal::new(None),
            ink: RwSignal::new(None),
            editing: RwSignal::new(None),
            color_notice: RwSignal::new(None),
            marks: RwSignal::new(Vec::new()),
            mark_draft: RwSignal::new(None),
            is_redacting: RwSignal::new(false),
            find: Find::new(app),
            matches: RwSignal::new(Vec::new()),
            goal: StoredValue::new(None),
        };
        app.moved_to(pane, start.page, false);
        viewer.choose_zoom();
        viewer.keep_place();
        viewer.follow_jumps();
        viewer.hold_unsaved();
        viewer
    }

    pub fn has_dark_pages(self) -> bool {
        self.view.with(|view| self.app.has_dark_pages(view))
    }

    /// Asks before the window closes over something that would be lost.
    fn hold_unsaved(self) {
        self.app.hold_while(move || {
            let name = self.document.path.with(|path| file_name(path).to_owned());
            if self.marks.with(|marks| !marks.is_empty()) {
                let reason = format!("There are marked areas in “{name}” that have not been removed yet.");
                return Some((Stake::Decision, reason));
            }
            let is_writing = self.editing.with(Option::is_some);
            is_writing.then(|| (Stake::Words, format!("You are still writing in “{name}”.")))
        });
    }
}
