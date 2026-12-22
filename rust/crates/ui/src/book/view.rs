use crate::{
    api::Project,
    browser::{is_editable, on_window_key, open_externally},
    sidebar::OpenDocuments,
    state::{App, Jump, use_app},
    widgets::{Glyph, IconButton},
};
use leptos::{html, prelude::*, task::spawn_local};
use model::{epub::Book, search::Place};
use uuid::Uuid;
use wasm_bindgen::{JsCast, closure::Closure};

#[derive(Clone, Copy)]
pub struct BookDocument {
    app: App,
    pane: Uuid,
    path: Memo<String>,
    pub book: RwSignal<Option<Book>>,
    pub chapter: Memo<usize>,
}

impl BookDocument {
    fn open(app: App, project: Project, pane: Uuid, path: Memo<String>) -> Self {
        let chapter = Memo::new(move |_| app.pane(pane).map_or(0, |pane| pane.view.page));
        let document = Self { app, pane, path, book: RwSignal::new(None), chapter };
        spawn_local(async move {
            match project.book(&path.get_untracked()).await {
                Ok(book) => document.book.set(Some(book)),
                Err(error) => app.report(error),
            }
        });
        Effect::new(move || {
            if document.book.with(Option::is_some)
                && let Some(Jump::Place(Place::Chapter(chapter))) = app.take_jump(pane)
            {
                document.go_to(chapter);
            }
        });
        document
    }

    pub fn go_to(self, chapter: usize) {
        let count = self.book.with_untracked(|book| book.as_ref().map_or(0, |book| book.chapters.len()));
        self.app.update_view(self.pane, |view| view.page = chapter.min(count.saturating_sub(1)));
    }

    fn step(self, by: isize) {
        self.go_to(self.chapter.get_untracked().saturating_add_signed(by));
    }
}

#[component]
pub fn BookView(pane: Uuid) -> impl IntoView {
    let app = use_app();
    let Some(project) = app.project() else { return ().into_any() };
    let path = Memo::new(move |known: Option<&String>| {
        app.pane(pane).map(|pane| pane.path).or(known.cloned()).unwrap_or_default()
    });
    let document = BookDocument::open(app, project, pane, path);
    OpenDocuments::register(pane, document.into());
    on_window_key(move |event| {
        let is_mine = untrack(|| app.is_focused(pane)) && app.overlay.with_untracked(Option::is_none);
        if is_mine && !is_editable(event.target()) && !event.ctrl_key() && !event.alt_key() {
            match event.key().as_str() {
                "ArrowRight" => document.step(1),
                "ArrowLeft" => document.step(-1),
                _ => {}
            }
        }
    });

    let frame = NodeRef::<html::Iframe>::new();
    let address = Memo::new(move |_| {
        let href =
            document.book.with(|book| Some(book.as_ref()?.chapters.get(document.chapter.get())?.href.clone()))?;
        Some(document.path.with(|path| project.book_file_url(path, &href)))
    });
    let look =
        Memo::new(move |_| chapter_style(app.settings.with(|settings| settings.editor_font_size), app.is_dark.get()));
    // The look can change while a chapter is open.
    Effect::new(move || {
        let look = look.get();
        if let Some(page) = frame.get().and_then(|frame| frame.content_document()) {
            apply_style(&page, &look);
        }
    });
    let loaded = move |_| {
        let Some(page) = frame.get_untracked().and_then(|frame| frame.content_document()) else { return };
        apply_style(&page, &look.get_untracked());
        send_links_outside(&page);
    };
    let title = move || {
        document.book.with(|book| {
            book.as_ref()
                .and_then(|book| book.chapters.get(document.chapter.get()))
                .map(|chapter| chapter.title.clone())
        })
    };
    let progress = move || {
        let count = document.book.with(|book| book.as_ref().map_or(0, |book| book.chapters.len()));
        format!("{} of {count}", document.chapter.get() + 1)
    };
    view! {
        <div class="book">
            <div class="toolbar" role="toolbar" aria-label="Book">
                <IconButton glyph=Glyph::Back label="Previous chapter (←)" press=move |_| document.step(-1) />
                <IconButton glyph=Glyph::Forward label="Next chapter (→)" press=move |_| document.step(1) />
                <span class="book-chapter">{title}</span>
                <span class="toolbar-space"></span>
                <span class="book-progress">{progress}</span>
            </div>
            // The page can neither run scripts nor go online. The server says so as well.
            <iframe class="book-page" title="Chapter" sandbox="allow-same-origin" src=address node_ref=frame on:load=loaded></iframe>
        </div>
    }
    .into_any()
}

/// Comfortable margins and the app's colours, on top of the book's own design.
fn chapter_style(font_size: u8, dark: bool) -> String {
    let colors = if dark {
        "html { background: #1b201d; color-scheme: dark } body, body * { color: #dfe6e0 !important; background-color: transparent !important }"
    } else {
        "html { background: #fff }"
    };
    format!(
        "html {{ font-size: {}px }} :where(body) {{ font-family: \"Source Serif 4\", \"Noto Serif\", Charter, Georgia, serif }} body {{ max-width: 40em; margin: 0 auto !important; padding: 2.5em 1.5em 5em !important; \
         line-height: 1.6 }} img, svg {{ max-width: 100%; height: auto }} {colors}",
        font_size + 2
    )
}

fn apply_style(page: &web_sys::Document, css: &str) {
    const ID: &str = "reader-style";
    let known = page.get_element_by_id(ID);
    let style = known.or_else(|| {
        let style = page.create_element("style").ok()?;
        style.set_id(ID);
        page.document_element()?.append_child(&style).ok()?;
        Some(style)
    });
    if let Some(style) = style {
        style.set_text_content(Some(css));
    }
}

/// Links to websites open in the browser instead of replacing the chapter.
fn send_links_outside(page: &web_sys::Document) {
    let clicked = Closure::<dyn Fn(web_sys::MouseEvent)>::new(|event: web_sys::MouseEvent| {
        // Elements of another page are not instances of this page's classes, so they are only cast, not checked.
        let link = event
            .target()
            .and_then(|target| target.unchecked_into::<web_sys::Element>().closest("a[href]").ok().flatten());
        let address = link.and_then(|link| link.get_attribute("href")).unwrap_or_default();
        if address.starts_with("http://") || address.starts_with("https://") {
            event.prevent_default();
            open_externally(&address);
        }
    });
    let _ = page.add_event_listener_with_callback("click", clicked.as_ref().unchecked_ref());
    // Lives as long as the page it listens to.
    clicked.forget();
}
