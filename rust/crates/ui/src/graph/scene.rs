//! One open graph: what it shows, and the loop that paints it for as long as anything moves.

use super::drawing::{Paint, Painter};
use crate::{
    api::Project,
    browser,
    state::{App, use_app},
};
use graph::{Filters, Node, Point, Stage};
use leptos::{html, prelude::*, task::spawn_local};
use model::{
    document::DocumentKind,
    file::{FileOperation, file_name, file_stem},
    link::{Graph, GraphPlaces},
};

#[derive(Clone, Copy)]
pub struct Scene {
    pub app: App,
    project: Project,
    pub stage: StoredValue<Stage, LocalStorage>,
    painter: StoredValue<Option<Painter>, LocalStorage>,
    pub canvas: NodeRef<html::Canvas>,
    pub size: Signal<(f64, f64)>,
    graph: StoredValue<Graph>,
    places: StoredValue<GraphPlaces>,

    pub filters: RwSignal<Filters>,
    pub query: RwSignal<String>,
    /// Shows the documents as a list instead.
    pub is_list: RwSignal<bool>,
    /// Goes up when there are other dots.
    pub revision: RwSignal<u32>,
    pub hovered: RwSignal<Option<usize>>,
    pub selected: RwSignal<Option<usize>>,
    /// The next picture has been asked for already.
    is_waiting: StoredValue<bool>,
    has_contrast: Signal<bool>,
}

/// Seconds since the page was opened.
pub fn now() -> f64 {
    window().performance().map_or(0.0, |clock| clock.now() / 1000.0)
}

impl Scene {
    pub fn new(project: Project, canvas: NodeRef<html::Canvas>, size: Signal<(f64, f64)>) -> Self {
        Self {
            app: use_app(),
            project,
            stage: StoredValue::new_local(Stage::default()),
            painter: StoredValue::new_local(None),
            canvas,
            size,
            graph: StoredValue::new(Graph::default()),
            places: StoredValue::new(GraphPlaces::new()),
            filters: RwSignal::new(Filters::default()),
            query: RwSignal::new(String::new()),
            is_list: RwSignal::new(false),
            revision: RwSignal::new(0),
            hovered: RwSignal::new(None),
            selected: RwSignal::new(None),
            is_waiting: StoredValue::new(false),
            has_contrast: browser::prefers_contrast(),
        }
    }

    /// Asks for the documents and links, the first time also for the places of the dots.
    pub fn load(self) {
        let is_first = self.graph.with_value(|graph| graph.nodes.is_empty());
        spawn_local(async move {
            if is_first && let Ok(places) = self.project.graph_places().await {
                self.places.try_set_value(places);
            }
            match self.project.graph().await {
                Ok(found) if self.graph.try_with_value(|known| is_first || *known != found) == Some(true) => {
                    self.graph.set_value(found);
                    self.build(is_first);
                }
                Ok(_) => {}
                Err(error) => self.app.report(error),
            }
        });
    }

    /// Shows what the filters let through. `fits` brings all of it into view.
    pub fn build(self, fits: bool) {
        let center = untrack(|| self.current_note());
        let filters = self.filters.get_untracked();
        self.stage.update_value(|stage| {
            self.graph.with_value(|graph| {
                self.places.with_value(|places| stage.build(graph, &filters, center.as_deref(), places, fits, now()));
            });
        });
        self.revision.update(|revision| *revision += 1);
        self.draw();
    }

    /// The note that the local graph is about: the one in front, or else the first one that is open.
    pub fn current_note(self) -> Option<String> {
        self.app.session.with(|session| {
            let is_note = |kind| kind == DocumentKind::Markdown;
            let first = || session.tabs.iter().flat_map(|tab| &tab.panes).find(|pane| is_note(pane.kind));
            session.focused().filter(|pane| is_note(pane.kind)).or_else(first).map(|pane| pane.path.clone())
        })
    }

    /// Changes something and paints it.
    pub fn change(self, change: impl FnOnce(&mut Stage)) {
        self.stage.try_update_value(change);
        self.draw();
    }

    /// Paints with the next picture of the screen, and goes on until everything rests.
    pub fn draw(self) {
        if self.is_waiting.try_get_value() == Some(false) {
            self.is_waiting.set_value(true);
            request_animation_frame(move || self.paint());
        }
    }

    fn paint(self) {
        if self.is_waiting.try_set_value(false).is_some() {
            return;
        }
        let Some(canvas) = self.canvas.get_untracked().filter(|canvas| canvas.client_width() > 0) else { return };
        let size = self.size.get_untracked();
        let ratio = browser::pixel_ratio();
        let (width, height) = ((size.0 * ratio) as u32, (size.1 * ratio) as u32);
        // Setting the size clears the canvas, even when it stays the same.
        if (canvas.width(), canvas.height()) != (width, height) {
            canvas.set_width(width);
            canvas.set_height(height);
        }
        let current = untrack(|| self.current_note());
        self.painter.update_value(|painter| {
            if painter.is_none() {
                *painter = Painter::new(&canvas);
            }
        });
        let time = now();
        let places = self.stage.try_update_value(|stage| {
            stage.advance(time, size);
            self.painter.with_value(|painter| {
                let Some(painter) = painter else { return };
                painter.paint(
                    stage,
                    &Paint {
                        size,
                        ratio,
                        current: current.as_deref(),
                        is_dark: self.app.is_dark.get_untracked(),
                        has_contrast: self.has_contrast.get_untracked(),
                    },
                );
            });
            stage.take_places()
        });
        if let Some(places) = places.flatten() {
            self.keep(places);
        }
        if self.stage.with_value(Stage::needs_pictures) {
            self.draw();
        }
        self.tell_focus();
    }

    /// The pill and the list are no part of the canvas.
    fn tell_focus(self) {
        let (hovered, selected) = self.stage.with_value(|stage| (stage.hovered, stage.selected));
        if self.hovered.get_untracked() != hovered {
            self.hovered.set(hovered);
        }
        if self.selected.get_untracked() != selected {
            self.selected.set(selected);
        }
    }

    fn keep(self, places: GraphPlaces) {
        // Those that a filter hides at the moment keep theirs.
        self.places.update_value(|known| known.extend(places));
        let places = self.places.get_value();
        spawn_local(async move {
            // It is only how the graph looks, and not worth a message.
            let _ = self.project.save_graph_places(&places).await;
        });
    }

    pub fn point(self, event: &web_sys::MouseEvent) -> Point {
        Point::new(f64::from(event.offset_x()), f64::from(event.offset_y()))
    }

    /// Opens the document of a dot. A note that is missing gets written.
    pub fn open(self, node: &Node, is_behind: bool) {
        let app = self.app;
        let show = move |path: &str| if is_behind { app.open_behind(path) } else { app.open(path) };
        if !node.is_missing {
            return show(&node.path);
        }
        let name = file_stem(&format!("{}.md", node.label.trim_end_matches(".md"))).to_owned();
        app.operate(FileOperation::CreateNote { parent: String::new(), name }, move |path| {
            if let Some(path) = path {
                show(&path);
                app.tell(format!("Created “{}”", file_name(&path)));
            }
        });
    }

    pub fn open_selected(self) {
        let node = self.stage.with_value(|stage| Some(stage.snapshot.nodes[stage.selected?].clone()));
        if let Some(node) = node {
            self.open(&node, false);
        }
    }
}
