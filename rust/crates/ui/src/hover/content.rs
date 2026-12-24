//! A look into a file without opening it.

use crate::{
    api::Project,
    notes::{rich_html, typeset},
    state::use_app,
    widgets::{Glyph, Icon},
};
use leptos::{html, prelude::*, task::spawn_local};
use model::{
    book::Book,
    document::DocumentKind,
    file::file_name,
    markdown::RenderRequest,
    pdf::{PageSize, PdfInfo},
};

/// Long texts are cut, notes a little later than others.
const MOST_LETTERS: usize = 16_000;
const MOST_LETTERS_OF_NOTE: usize = 128_000;
/// The pages are drawn a little larger than they appear, to be sharp.
const PAGE_SCALE: f64 = 1.5;

#[component]
pub fn Content(path: String) -> impl IntoView {
    let app = use_app();
    let Some(project) = app.project() else { return ().into_any() };
    match DocumentKind::detect(&path) {
        Some(DocumentKind::Pdf) => view! { <Pages project path /> }.into_any(),
        Some(DocumentKind::Image) => {
            view! { <img class="hover-picture" alt="" src=project.file_url(&path) /> }.into_any()
        }
        Some(DocumentKind::Epub) => view! { <Beginning project path /> }.into_any(),
        Some(DocumentKind::Markdown) => view! { <Note project path /> }.into_any(),
        Some(DocumentKind::Rtf) => view! { <RichText project path /> }.into_any(),
        Some(DocumentKind::Text | DocumentKind::Json) => view! { <Text project path /> }.into_any(),
        _ => view! { <Unknown path /> }.into_any(),
    }
}

/// Loads something for the card, unless it is gone by then.
fn load<T: Send + Sync + 'static>(ask: impl Future<Output = Option<T>> + 'static) -> ReadSignal<Option<T>> {
    let (loaded, set_loaded) = signal(None);
    spawn_local(async move {
        if let Some(value) = ask.await {
            set_loaded.try_set(Some(value));
        }
    });
    loaded
}

#[component]
fn Waiting() -> impl IntoView {
    view! { <div class="hover-waiting"><span class="spinner"></span></div> }
}

#[component]
fn Pages(project: Project, path: String) -> impl IntoView {
    let asked = path.clone();
    let info = load(async move { project.pdf_info(&asked).await.ok() });
    let pages = move |info: PdfInfo| {
        let page = |(index, page): (usize, &PageSize)| {
            let address = project.page_url(&path, index, PAGE_SCALE, false, &info.version, &[]);
            view! { <img alt="" loading="lazy" src=address style:aspect-ratio=format!("{} / {}", page.width, page.height) /> }
        };
        view! { <div class="hover-pages">{info.pages.iter().enumerate().map(page).collect_view()}</div> }.into_any()
    };
    move || info.get().map_or_else(|| view! { <Waiting /> }.into_any(), &pages)
}

/// The first chapter of a book.
#[component]
fn Beginning(project: Project, path: String) -> impl IntoView {
    let asked = path.clone();
    let book = load(async move { project.book(&asked).await.ok() });
    let page = move |book: Book| {
        let address = book.chapters.first().map(|chapter| project.book_file_url(&path, &chapter.href));
        view! { <iframe class="hover-book" aria-label=book.title sandbox="" src=address></iframe> }.into_any()
    };
    move || book.get().map_or_else(|| view! { <Waiting /> }.into_any(), &page)
}

#[component]
fn Note(project: Project, path: String) -> impl IntoView {
    let app = use_app();
    let page = NodeRef::<html::Article>::new();
    let rendered = load(async move {
        let text = cut(project.text(&path).await.ok()?.text, MOST_LETTERS_OF_NOTE);
        project.render(&RenderRequest { path, text }).await.ok()
    });
    Effect::new(move || {
        if let (Some(page), Some(note)) = (page.get(), rendered.get()) {
            let dark = app.is_dark.get();
            spawn_local(async move { typeset(&page, &note.html, dark).await });
        }
    });
    view! { <article class="note-page rendered hover-note" node_ref=page on:click=|event| event.prevent_default()></article> }
}

#[component]
fn Text(project: Project, path: String) -> impl IntoView {
    let text = load(async move { Some(cut(project.text(&path).await.ok()?.text, MOST_LETTERS)) });
    view! { <pre class="hover-text">{text}</pre> }
}

#[component]
fn RichText(project: Project, path: String) -> impl IntoView {
    let app = use_app();
    let document = load(async move { rtf::read(&project.text(&path).await.ok()?.text).ok() });
    let html = move || {
        document.with(|document| {
            document.as_ref().map(|document| rich_html(&document.text, &document.runs, app.is_dark.get(), app.fonts))
        })
    };
    view! { <div class="hover-text hover-rich" inner_html=move || html().unwrap_or_default()></div> }
}

/// Files of other programs show their name.
#[component]
fn Unknown(path: String) -> impl IntoView {
    let kind = path.rsplit_once('.').map(|(_, ending)| format!("{} file", ending.to_uppercase()));
    view! {
        <div class="hover-unknown">
            <Icon glyph=Glyph::Document />
            <strong>{file_name(&path).to_owned()}</strong>
            <small>{kind}</small>
        </div>
    }
}

fn cut(mut text: String, most: usize) -> String {
    if let Some((end, _)) = text.char_indices().nth(most) {
        text.truncate(end);
    }
    text
}
