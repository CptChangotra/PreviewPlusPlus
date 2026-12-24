use crate::{api::Project, browser::use_size, find::Find, state::App};
use leptos::{html, prelude::*};
use model::{
    pdf::{PageMatch, TextLine},
    session::Zoom,
};
use uuid::Uuid;

/// Around the picture, in CSS pixels.
const MARGIN: f64 = 8.0;

/// One view of a picture.
#[derive(Clone, Copy)]
pub struct PictureDocument {
    pub app: App,
    pub project: Project,
    pub pane: Uuid,
    pub path: Memo<String>,
    pub zoom: Memo<Zoom>,
    /// Quarter turns, clockwise.
    pub turns: Memo<u8>,
    /// Size of the picture itself. Zero until it has arrived.
    pub natural: RwSignal<(f64, f64)>,
    /// Size of the room it has.
    pub room: Signal<(f64, f64)>,
    pub area: NodeRef<html::Div>,
    /// The words in the picture, counted in its pixels.
    pub lines: RwSignal<Vec<TextLine>>,
    pub find: Find,
    pub matches: RwSignal<Vec<PageMatch>>,
    /// The match that is to be shown as soon as it is found.
    pub(super) goal: StoredValue<Option<usize>>,
}

impl PictureDocument {
    pub fn new(app: App, project: Project, pane: Uuid, path: Memo<String>) -> Self {
        let area = NodeRef::new();
        let zoom = Memo::new(move |_| app.pane(pane).and_then(|pane| pane.view.zoom).unwrap_or(Zoom::FitPage));
        let turns = Memo::new(move |_| app.pane(pane).map_or(0, |pane| pane.view.turns));
        Self {
            app,
            project,
            pane,
            path,
            zoom,
            turns,
            natural: RwSignal::new((0.0, 0.0)),
            room: use_size(area),
            area,
            lines: RwSignal::default(),
            find: Find::new(app),
            matches: RwSignal::default(),
            goal: StoredValue::new(None),
        }
    }

    /// 1 shows the picture in its own size.
    pub fn factor(self) -> f64 {
        match self.zoom.get() {
            Zoom::Scale(factor) => factor,
            Zoom::FitWidth => self.fitting().0,
            Zoom::FitPage => self.fitting().0.min(self.fitting().1),
        }
        .clamp(Zoom::MIN, Zoom::MAX)
    }

    /// What fits the width and the height.
    fn fitting(self) -> (f64, f64) {
        let (width, height) = self.natural.get();
        // Standing on its side, the picture is as wide as it is high.
        let (width, height) = if self.turns.get() % 2 == 1 { (height, width) } else { (width, height) };
        let room = self.room.get();
        ((room.0 - 2.0 * MARGIN) / width.max(1.0), (room.1 - 2.0 * MARGIN) / height.max(1.0))
    }

    pub fn zoom_by(self, by: f64) {
        self.set_zoom(Zoom::step(untrack(|| self.factor()), by, &[]));
    }

    pub fn set_zoom(self, zoom: Zoom) {
        self.app.update_view(self.pane, |view| view.zoom = Some(zoom));
    }

    /// Turns the view, not the file.
    pub fn turn(self, by: i8) {
        self.app.update_view(self.pane, |view| view.turns = (view.turns as i8 + by).rem_euclid(4) as u8);
    }
}
