//! What the highlighted document looks like.

use crate::{
    browser,
    state::{App, OpenDocument, use_app},
    widgets::{Glyph, Icon},
};
use leptos::{prelude::*, task::spawn_local};
use model::{document::DocumentKind, session::Pane};
use std::time::Duration;

/// Tabs that are only passed are not looked at.
const PATIENCE: Duration = Duration::from_millis(50);
/// Texts are shown up to here.
const MAX_LETTERS: usize = 2400;
/// As high as in `35-dialogs.css`.
const PAGE_HEIGHT: f64 = 262.0;

/// What is known about the document.
#[derive(Clone, PartialEq)]
enum Shown {
    /// The address of a picture, and how many pages there are.
    Picture(String, Option<usize>),
    Text(String),
    Book {
        title: String,
        chapter: Option<String>,
    },
}

#[component]
pub fn Preview(pane: Pane) -> impl IntoView {
    let app = use_app();
    let shown = RwSignal::new(None::<Shown>);
    let loading = pane.clone();
    let timer = set_timeout_with_handle(
        move || {
            spawn_local(async move {
                if let Some(found) = look(app, &loading).await {
                    // The highlight may have moved on.
                    shown.try_set(Some(found));
                }
            });
        },
        PATIENCE,
    );
    on_cleanup(move || {
        if let Ok(timer) = timer {
            timer.clear();
        }
    });
    let page = pane.view.page + 1;
    let place = move || match shown.get() {
        Some(Shown::Picture(_, Some(count))) => format!("Page {page} of {count}"),
        _ => String::new(),
    };
    let kind = pane.kind;
    let content = move || match (kind, shown.get()) {
        (DocumentKind::Graph, _) => {
            view! { <div class="switcher-card"><Icon glyph=Glyph::Graph /><strong>"Workspace Graph"</strong></div> }
                .into_any()
        }
        (_, Some(Shown::Picture(address, _))) => view! { <img src=address alt="" /> }.into_any(),
        (_, Some(Shown::Text(text))) if text.is_empty() => {
            let empty = match kind {
                DocumentKind::Markdown => "(Empty Markdown note)",
                DocumentKind::Rtf => "(Empty RTF file)",
                DocumentKind::Json => "(Empty JSON file)",
                _ => "(Empty Text file)",
            };
            view! { <pre class="muted">{empty}</pre> }.into_any()
        }
        (_, Some(Shown::Text(text))) => view! { <pre>{text}</pre> }.into_any(),
        (_, Some(Shown::Book { title, chapter })) => view! {
            <div class="switcher-card">
                <Icon glyph=Glyph::FileBook />
                <strong>{title}</strong>
                <small>{chapter}</small>
            </div>
        }
        .into_any(),
        (_, None) => view! { <div class="switcher-card" aria-busy="true"></div> }.into_any(),
    };
    view! {
        <header>
            <Icon glyph=Glyph::for_kind(kind) />
            <strong>{pane.title().to_owned()}</strong>
            <small>{place}</small>
        </header>
        <div class="switcher-page">{content}</div>
    }
}

/// Takes what is open already, and asks the server for the rest.
async fn look(app: App, pane: &Pane) -> Option<Shown> {
    let project = app.project()?;
    let open = untrack(|| app.document(pane.id));
    let path = pane.path.as_str();
    match pane.kind {
        DocumentKind::Pdf => {
            let known = match open {
                Some(OpenDocument::Pdf(viewer)) => viewer.document.info.get_untracked(),
                _ => None,
            };
            let info = match known {
                Some(info) => info,
                None => project.pdf_info(path).await.ok()?,
            };
            let page = pane.view.page.min(info.pages.len().checked_sub(1)?);
            let scale = PAGE_HEIGHT * browser::pixel_ratio() / info.pages[page].height;
            let address = project.page_url(path, page, (scale * 100.0).ceil() / 100.0, false, &info.version, &[]);
            Some(Shown::Picture(address, Some(info.pages.len())))
        }
        DocumentKind::Image => Some(Shown::Picture(project.file_url(path), None)),
        DocumentKind::Markdown | DocumentKind::Text | DocumentKind::Rtf | DocumentKind::Json => {
            let text = match open {
                Some(OpenDocument::Note(editor)) => editor.document.text.get_untracked(),
                _ => {
                    let file = project.text(path).await.ok()?.text;
                    if pane.kind == DocumentKind::Rtf { rtf::read(&file).ok()?.text } else { file }
                }
            };
            Some(Shown::Text(text.chars().take(MAX_LETTERS).collect()))
        }
        DocumentKind::Epub => {
            let book = project.book(path).await.ok()?;
            let index = pane.view.page;
            let count = book.chapters.len();
            let chapter =
                book.chapters.get(index).map(|found| format!("Chapter {} of {count}: {}", index + 1, found.title));
            Some(Shown::Book { title: book.title.clone(), chapter })
        }
        DocumentKind::Graph => None,
    }
}
