//! The outline of whatever is open.

use super::{OpenDocument, pages::Pages};
use crate::{
    pdf::Viewer,
    state::{Jump, use_app},
};
use leptos::prelude::*;

#[component]
pub fn Contents(document: Signal<Option<OpenDocument>>) -> impl IntoView {
    move || match document.get() {
        Some(OpenDocument::Pdf(viewer)) => view! { <PdfContents viewer /> }.into_any(),
        Some(OpenDocument::Note(note)) => {
            let app = use_app();
            let entries = Signal::derive(move || {
                note.rendered.with(|rendered| {
                    let headings = rendered.headings.iter();
                    headings
                        .map(|heading| Entry {
                            title: heading.title.clone(),
                            level: heading.level - 1,
                            target: heading.line,
                        })
                        .collect()
                })
            });
            let go = move |line: usize| {
                let slug = note.rendered.with_untracked(|rendered| {
                    rendered.headings.iter().find(|heading| heading.line == line).map(|heading| heading.slug.clone())
                });
                app.jump.set(slug.map(|slug| (note.pane, Jump::Heading(slug))));
            };
            view! { <EntryList entries current=Signal::stored(None) go empty="This note has no headings." /> }
                .into_any()
        }
        Some(OpenDocument::Book(book)) => {
            let entries = Signal::derive(move || {
                book.book.with(|book| {
                    let chapters = book.iter().flat_map(|book| &book.chapters).enumerate();
                    chapters
                        .map(|(index, chapter)| Entry { title: chapter.title.clone(), level: 0, target: index })
                        .collect()
                })
            });
            let current = Signal::derive(move || Some(book.chapter.get()));
            view! { <EntryList entries current go=move |chapter| book.go_to(chapter) empty="" /> }.into_any()
        }
        None => ().into_any(),
    }
}

/// The table of contents, if the file has one, above the pages.
#[component]
fn PdfContents(viewer: Viewer) -> impl IntoView {
    let entries = Memo::new(move |_| {
        viewer.document.info.with(|info| {
            let outline = info.iter().flat_map(|info| &info.outline);
            outline
                .map(|item| Entry { title: item.title.clone(), level: item.level, target: item.page })
                .collect::<Vec<_>>()
        })
    });
    let page = Memo::new(move |_| viewer.view.with(|view| view.page));
    // The last entry at or before the current page is where the reader is.
    let current = Signal::derive(move || {
        entries.with(|entries| entries.iter().map(|entry| entry.target).filter(|target| *target <= page.get()).max())
    });
    view! {
        <Show when=move || entries.with(|entries| !entries.is_empty())>
            <details class="outline" open>
                <summary>"Table of contents"</summary>
                <EntryList entries=entries current go=move |page| viewer.go_to(page) empty="" />
            </details>
        </Show>
        <Pages viewer />
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub title: String,
    pub level: usize,
    /// A page, chapter or line.
    pub target: usize,
}

#[component]
fn EntryList(
    #[prop(into)] entries: Signal<Vec<Entry>>,
    current: Signal<Option<usize>>,
    #[prop(into)] go: Callback<usize>,
    empty: &'static str,
) -> impl IntoView {
    view! {
        <ul class="entries">
            {move || entries.get().into_iter().map(|entry| view! {
                <li style:--depth=entry.level.to_string()>
                    <button type="button" class:current=move || current.get() == Some(entry.target) on:click=move |_| go.run(entry.target)>
                        {entry.title}
                    </button>
                </li>
            }).collect_view()}
        </ul>
        <Show when=move || entries.with(Vec::is_empty)>
            <p class="panel-hint">{empty}</p>
        </Show>
    }
}
