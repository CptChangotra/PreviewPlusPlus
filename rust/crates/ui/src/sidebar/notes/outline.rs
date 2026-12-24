use super::{SpaceEmpty, SpaceHeader, tasks::tasks};
use crate::{
    browser,
    notes::{Editor, create_note},
    state::Jump,
    steering::use_rows,
    widgets::{Glyph, Icon},
};
use leptos::prelude::*;
use model::{markdown::RenderedLink, search::Place, session::MarkdownMode};

#[derive(Clone, Debug, PartialEq)]
pub enum Entry {
    Heading { level: usize, title: String, slug: String, line: usize },
    Task { is_done: bool, text: String, line: usize },
}

impl Entry {
    const fn line(&self) -> usize {
        match self {
            Self::Heading { line, .. } | Self::Task { line, .. } => *line,
        }
    }
}

/// The headings of a note with the tasks below them, then its links.
#[component]
pub fn Outline(editor: Editor) -> impl IntoView {
    let document = editor.document;
    let app = document.app;
    let entries = Memo::new(move |_| {
        let mut entries = document.text.with(|text| tasks(text));
        document.rendered.with(|note| {
            entries.extend(note.headings.iter().map(|heading| Entry::Heading {
                level: heading.level,
                title: heading.title.clone(),
                slug: heading.slug.clone(),
                line: heading.line,
            }));
        });
        entries.sort_by_key(Entry::line);
        entries
    });
    let links = Memo::new(move |_| {
        let listed = app.settings.with(|settings| settings.views.listed);
        let is_listed = |link: &&RenderedLink| if link.is_external { listed.hyperlinks } else { listed.links };
        document.rendered.with(|note| note.links.iter().filter(is_listed).cloned().collect::<Vec<_>>())
    });
    let is_reading = Memo::new(move |_| document.mode() == MarkdownMode::Read);
    let jump = move |jump: Jump| app.jump.set(Some((document.pane, jump)));
    let row = move |entry: Entry| match entry {
        Entry::Heading { level, title, slug, .. } => view! {
            <div class="outline-row">
                <span class="level">{format!("H{level}")}</span>
                <button type="button" on:click=move |_| jump(Jump::Heading(slug.clone()))>{title}</button>
            </div>
        }
        .into_any(),
        Entry::Task { is_done, text, line } => view! {
            <div class="outline-row">
                <input
                    type="checkbox"
                    aria-label=text.clone()
                    checked=is_done
                    disabled=is_reading
                    on:click=move |event| {
                        event.prevent_default();
                        editor.toggle_task(line);
                    }
                />
                <button type="button" on:click=move |_| jump(Jump::Place(Place::Line(line)))>{text}</button>
            </div>
        }
        .into_any(),
    };
    let link = move |link: RenderedLink| {
        let label = if link.label.is_empty() { link.target.clone() } else { link.label.clone() };
        let open = move |_| match &link.path {
            _ if link.is_external => browser::open_externally(&link.target),
            Some(path) => app.open_link(document.pane, path, link.anchor.clone()),
            None => create_note(document, &link.target),
        };
        view! { <button type="button" class="outline-link" on:click=open><Icon glyph=Glyph::Link /><span>{label}</span></button> }
    };
    let list = NodeRef::new();
    use_rows(app, list);
    view! {
        <SpaceHeader title="Outline & Tasks" />
        <div class="space-line"></div>
        <Show
            when=move || entries.with(|entries| !entries.is_empty()) || links.with(|links| !links.is_empty())
            fallback=|| view! {
                <SpaceEmpty
                    glyph=Glyph::Brain
                    title="No Headings or Tasks"
                    text="Headings (#) and checklists (- [ ]) from your note appear here."
                />
            }
        >
            <div class="space-scroll cards" node_ref=list>
                {move || entries.get().into_iter().map(row).collect_view()}
                {move || links.get().into_iter().map(link).collect_view()}
            </div>
        </Show>
    }
}
