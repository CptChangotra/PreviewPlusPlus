//! What a small viewer shows, and which part of it.

use super::fit::{allowed, fitting, is_upright};
use crate::{
    api::Project,
    browser::use_size,
    pdf::geometry::{
        layout::{Anchor, Layout},
        selection::{SelectedPage, Selection, Texts, selected},
    },
    state::App,
};
use leptos::{html, prelude::*, task::spawn_local};
use model::{
    app::ErrorCode,
    pdf::{PageLink, PageLinkTarget, PdfInfo},
    session::{PdfLayout, Zoom},
};
use std::collections::HashSet;

/// Air above the first page. The pages of a document keep a little more on their sides.
const START: f64 = 6.0;

#[derive(Clone, Copy)]
pub struct Embedded {
    pub app: App,
    pub project: Project,
    pub path: StoredValue<String>,
    /// The page the note asks for.
    first: usize,
    pub info: RwSignal<Option<PdfInfo>>,
    pub problem: RwSignal<Option<String>>,
    pub viewport: NodeRef<html::Div>,
    pub size: Signal<(f64, f64)>,
    /// `None` for as long as the page fits.
    zoom: RwSignal<Option<f64>>,
    pub layout: Memo<Layout>,
    pub top: RwSignal<f64>,
    /// Where the reader is, whatever the size of the pages.
    anchor: StoredValue<Anchor>,
    pub texts: RwSignal<Texts>,
    asked: StoredValue<HashSet<usize>>,
    pub links: RwSignal<Vec<PageLink>>,
    pub selection: RwSignal<Option<Selection>>,
    pub highlights: RwSignal<Vec<SelectedPage>>,
}

/// What comes back when the note is drawn again, which replaces the viewer.
#[derive(Clone)]
pub struct Remembered {
    anchor: Anchor,
    zoom: Option<f64>,
    info: Option<PdfInfo>,
    texts: Texts,
    links: Vec<PageLink>,
    highlights: Vec<SelectedPage>,
}

impl Embedded {
    pub fn new(app: App, project: Project, path: String, first: usize, before: Option<Remembered>) -> Self {
        let start = Anchor { page: first, fraction: 0.0 };
        let before = before.unwrap_or(Remembered {
            anchor: start,
            zoom: None,
            info: None,
            texts: Texts::new(),
            links: Vec::new(),
            highlights: Vec::new(),
        });
        let viewport = NodeRef::new();
        let size = use_size(viewport);
        let info = RwSignal::new(before.info);
        let zoom = RwSignal::new(before.zoom);
        let layout = Memo::new(move |_| {
            let size = size.get();
            info.with(|info| {
                let pages = info.as_ref().map(|info| info.pages.as_slice()).unwrap_or_default();
                let Some(page) = pages.get(first).or(pages.last()) else { return Layout::default() };
                let scale = zoom.get().unwrap_or_else(|| fitting(*page, size));
                Layout::new(pages, PdfLayout::Continuous, Zoom::Scale(scale), size, START, 0)
            })
        });
        let embedded = Self {
            app,
            project,
            path: StoredValue::new(path),
            first,
            info,
            problem: RwSignal::new(None),
            viewport,
            size,
            zoom,
            layout,
            top: RwSignal::new(0.0),
            anchor: StoredValue::new(before.anchor),
            asked: StoredValue::new(before.texts.keys().copied().collect()),
            texts: RwSignal::new(before.texts),
            links: RwSignal::new(before.links),
            selection: RwSignal::new(None),
            highlights: RwSignal::new(before.highlights),
        };
        embedded.load();
        embedded.follow_file();
        embedded.keep_place();
        embedded
    }

    pub fn remembered(self) -> Remembered {
        Remembered {
            anchor: self.anchor.get_value(),
            zoom: self.zoom.get_untracked(),
            info: self.info.get_untracked(),
            texts: self.texts.get_untracked(),
            links: self.links.get_untracked(),
            highlights: self.highlights.get_untracked(),
        }
    }

    fn load(self) {
        let path = self.path.get_value();
        spawn_local(async move {
            match self.project.pdf_info(&path).await {
                Ok(info) => {
                    let known = self.info.try_get_untracked().flatten().map(|known| known.version);
                    self.problem.try_set(None);
                    if known.as_ref() == Some(&info.version) {
                        return;
                    }
                    if known.is_some() {
                        self.forget_text();
                    }
                    self.info.try_set(Some(info));
                    if let Ok(links) = self.project.pdf_links(&path).await {
                        self.links.try_set(links);
                    }
                }
                Err(error) => {
                    let problem = if error.code == ErrorCode::NotFound {
                        format!("PDF not found: {path}")
                    } else {
                        error.message
                    };
                    self.info.try_set(None);
                    self.problem.try_set(Some(problem));
                }
            }
        });
    }

    /// The words may be elsewhere in a new version.
    fn forget_text(self) {
        self.selection.try_set(None);
        self.highlights.try_set(Vec::new());
        self.asked.try_update_value(HashSet::clear);
        self.texts.try_set(Texts::new());
    }

    fn follow_file(self) {
        Effect::new(move || {
            let is_changed = self.app.changed.with(|paths| self.path.with_value(|path| paths.contains(path)));
            if is_changed {
                self.load();
            }
        });
    }

    /// Whatever changes the size of the pages leaves the reader where they were.
    fn keep_place(self) {
        Effect::new(move || {
            let top = self.layout.with(|layout| layout.offset(self.anchor.get_value()));
            let Some(viewport) = self.viewport.get() else { return };
            if self.info.with(Option::is_some) && self.size.get().1 > 0.0 {
                viewport.set_scroll_top(top.round() as i32);
                self.top.set(top);
            }
        });
    }

    pub fn scrolled(self) {
        let Some(viewport) = self.viewport.get_untracked() else { return };
        let top = f64::from(viewport.scroll_top());
        self.top.set(top);
        self.anchor.set_value(self.layout.with_untracked(|layout| layout.anchor(top)));
    }

    fn go_to(self, page: usize) {
        self.anchor.set_value(Anchor { page, fraction: 0.0 });
        let top = self.layout.with_untracked(|layout| layout.top_of(page));
        if let Some(viewport) = self.viewport.get_untracked() {
            viewport.set_scroll_top(top.round() as i32);
        }
    }

    pub fn follow(self, link: &PageLinkTarget) {
        match link {
            PageLinkTarget::Page(page) => self.go_to(*page),
            PageLinkTarget::Url(address) => crate::browser::open_externally(address),
        }
    }

    /// "3 / 12"
    pub fn place(self) -> Option<String> {
        let count = self.info.with(|info| info.as_ref().map(|info| info.pages.len()))?;
        let page = self.layout.with(|layout| layout.page_at(self.top.get(), self.size.get().1));
        Some(format!("{} / {count}", page + 1))
    }

    pub fn scale(self) -> f64 {
        self.layout.with(|layout| layout.scale)
    }

    pub fn zoom_by(self, factor: f64) {
        self.zoom.set(Some(allowed(untrack(|| self.scale()) * factor)));
    }

    pub fn fit(self) {
        let page = self.info.with_untracked(|info| info.as_ref()?.pages.get(self.first).copied());
        if page.is_some_and(is_upright) {
            self.go_to(self.first);
        }
        self.zoom.set(None);
    }

    /// Fetches the words of a page, once.
    pub fn read_page(self, page: usize) {
        if self.asked.try_update_value(|asked| asked.insert(page)) != Some(true) {
            return;
        }
        let path = self.path.get_value();
        spawn_local(async move {
            if let Ok(lines) = self.project.pdf_text(&path, page).await {
                self.texts.try_update(|texts| texts.insert(page, lines));
            }
        });
    }

    pub fn selected(self) -> Vec<SelectedPage> {
        let Some(selection) = self.selection.get() else { return Vec::new() };
        self.texts.with(|texts| selected(texts, selection))
    }
}
