//! One view of a PDF.

use super::{
    document::PdfDocument,
    find::Find,
    layout::{Anchor, Layout, NATURAL_SCALE},
    placing::LoosePicture,
    pointer::Gesture,
    selection::{SelectedPage, Selection, selected},
    tools::Tool,
};
use crate::{
    browser::{Debounce, use_size},
    state::{App, Jump},
};
use leptos::{html, prelude::*};
use model::{
    file::file_name,
    pdf::{Annotation, AnnotationShape, InkColor, Point, RedactionMark},
    search::Place,
    session::{PdfLayout, ViewState, Zoom},
};
use uuid::Uuid;

const ZOOM_STEP: f64 = 1.15;
const MIN_ZOOM: f64 = 0.2;
const MAX_ZOOM: f64 = 6.0;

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
    /// The id of the selected annotation.
    pub selected: RwSignal<Option<String>>,
    pub gesture: StoredValue<Option<Gesture>>,
    /// The shape in motion.
    pub draft: RwSignal<Option<Draft>>,
    /// Strokes that will become one drawing.
    pub ink: RwSignal<Option<(usize, Vec<Vec<Point>>)>>,
    pub ink_pause: Debounce,
    pub editing: RwSignal<Option<Editing>>,
    /// Areas to redact, and the one being drawn.
    pub marks: RwSignal<Vec<RedactionMark>>,
    pub mark_draft: RwSignal<Option<RedactionMark>>,
    pub find: Find,
}

#[derive(Clone, PartialEq)]
pub struct Draft {
    pub page: usize,
    pub color: InkColor,
    pub shape: AnnotationShape,
}

/// Text being written into a note or text box.
#[derive(Clone, PartialEq)]
pub struct Editing {
    /// `None` for something new.
    pub id: Option<String>,
    pub draft: Draft,
}

impl Viewer {
    pub fn new(app: App, pane: Uuid, document: PdfDocument) -> Self {
        let container = NodeRef::new();
        let size = use_size(container);
        let view = Memo::new(move |_| app.pane(pane).map(|pane| pane.view).unwrap_or_default());
        let mode = Memo::new(move |_| view.with(|view| (view.pdf_layout, view.zoom)));
        let layout = Memo::new(move |_| {
            let (layout, zoom) = mode.get();
            // Scrolling changes the page all the time, and only this layout depends on it.
            let page = if layout == PdfLayout::Single { view.with(|view| view.page) } else { 0 };
            document.info.with(|info| {
                info.as_ref().map(|info| Layout::new(&info.pages, layout, zoom, size.get(), page)).unwrap_or_default()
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
            color: RwSignal::new(InkColor::Yellow),
            picture: RwSignal::new(None),
            selection: RwSignal::new(None),
            selected: RwSignal::new(None),
            gesture: StoredValue::new(None),
            draft: RwSignal::new(None),
            ink: RwSignal::new(None),
            ink_pause: Debounce::new(900),
            editing: RwSignal::new(None),
            marks: RwSignal::new(Vec::new()),
            mark_draft: RwSignal::new(None),
            find: Find::new(document),
        };
        viewer.keep_place();
        viewer.follow_jumps();
        app.hold_while(move || {
            let name = document.path.with(|path| file_name(path).to_owned());
            if viewer.marks.with(|marks| !marks.is_empty()) {
                return Some(format!("There are marked areas in “{name}” that have not been removed yet."));
            }
            let is_drawing = viewer.editing.with(Option::is_some) || viewer.ink.with(Option::is_some);
            is_drawing.then(|| format!("You are still writing in “{name}”."))
        });
        viewer
    }

    /// Stays at the same words when the zoom, the window or the pane changes.
    fn keep_place(self) {
        Effect::new(move || {
            self.layout.track();
            request_animation_frame(move || {
                let Some(container) = self.container.try_get_untracked().flatten() else { return };
                let top = self.layout.with_untracked(|layout| layout.offset(self.anchor.get_value()));
                container.set_scroll_top(top.round() as i32);
                self.layout.with_untracked(|layout| {
                    container.set_scroll_left(((layout.width - f64::from(container.client_width())) / 2.0) as i32);
                });
            });
        });
    }

    fn follow_jumps(self) {
        Effect::new(move || {
            // Without pages there is nowhere to go yet.
            if self.document.page_count() == 0 {
                return;
            }
            if let Some(Jump::Place(Place::Page(page))) = self.app.take_jump(self.pane) {
                self.go_to(page);
            }
        });
    }

    /// Called on every scroll event.
    pub fn scrolled(self) {
        let Some(container) = self.container.get_untracked() else { return };
        // A hidden tab reports position zero, which is not where the reader left off.
        if container.client_height() == 0 {
            return;
        }
        let top = f64::from(container.scroll_top());
        self.scroll.set(top);
        let (anchor, page) =
            self.layout.with_untracked(|layout| (layout.anchor(top), layout.page_at(top, self.size.get_untracked().1)));
        self.anchor.set_value(anchor);
        if self.view.with_untracked(|view| view.page != page && view.pdf_layout != PdfLayout::Single) {
            self.app.update_view(self.pane, |view| view.page = page);
        }
    }

    pub fn go_to(self, page: usize) {
        let page = page.min(self.document.page_count().saturating_sub(1));
        self.anchor.set_value(Anchor { page, fraction: 0.0 });
        self.app.update_view(self.pane, |view| view.page = page);
        request_animation_frame(move || {
            if let Some(container) = self.container.try_get_untracked().flatten() {
                container.set_scroll_top(self.layout.with_untracked(|layout| layout.top_of(page)) as i32);
            }
        });
    }

    /// Scrolls just far enough to show a point on a page.
    pub fn reveal(self, page: usize, y: f64) {
        if self.view.with_untracked(|view| view.pdf_layout == PdfLayout::Single) {
            return self.go_to(page);
        }
        let Some(container) = self.container.get_untracked() else { return };
        self.layout.with_untracked(|layout| {
            let Some(placed) = layout.placed(page) else { return };
            let target = placed.y + y * layout.scale;
            let (top, height) = (f64::from(container.scroll_top()), f64::from(container.client_height()));
            if target < top + 60.0 || target > top + height - 60.0 {
                container.set_scroll_top((target - height / 3.0).max(0.0) as i32);
            }
        });
    }

    pub fn step_page(self, by: isize) {
        let page = self.view.with_untracked(|view| view.page);
        self.go_to(page.saturating_add_signed(by));
    }

    pub fn zoom_factor(self) -> f64 {
        self.layout.with(|layout| layout.scale) / NATURAL_SCALE
    }

    pub fn zoom_by(self, steps: f64) {
        let current = self.layout.with_untracked(|layout| layout.scale) / NATURAL_SCALE;
        self.set_zoom(Zoom::Scale((current * ZOOM_STEP.powf(steps)).clamp(MIN_ZOOM, MAX_ZOOM)));
    }

    pub fn set_zoom(self, zoom: Zoom) {
        self.app.update_view(self.pane, |view| view.zoom = zoom);
    }

    /// The selected words, by page.
    pub fn selected_text(self) -> Vec<SelectedPage> {
        let Some(selection) = self.selection.get() else { return Vec::new() };
        self.document.texts.with(|texts| selected(texts, selection))
    }

    pub fn selected_annotation(self) -> Option<Annotation> {
        let id = self.selected.get()?;
        self.document.annotations.with(|all| all.iter().find(|annotation| annotation.id == id).cloned())
    }
}
