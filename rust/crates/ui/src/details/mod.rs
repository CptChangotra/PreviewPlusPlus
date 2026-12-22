//! The right side: who links here, and tags.

use crate::{
    api::Project,
    state::{Jump, use_app},
    widgets::{Glyph, IconButton},
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    link::{Mention, TagCount},
    search::Place,
};

#[component]
pub fn Details() -> impl IntoView {
    view! {
        <aside class="details" aria-label="Backlinks and tags">
            <Backlinks />
            <Tags />
        </aside>
    }
}

/// Asks the server again whenever files change or `input` does.
fn use_answers<I, T, F>(
    input: impl Fn() -> Option<I> + Send + Sync + 'static,
    ask: fn(Project, I) -> F,
) -> RwSignal<Vec<T>>
where
    I: Clone + PartialEq + Send + Sync + 'static,
    T: Send + Sync + 'static,
    F: Future<Output = crate::api::Result<Vec<T>>> + 'static,
{
    let app = use_app();
    let input = Memo::new(move |_| input());
    let answers = RwSignal::new(Vec::new());
    Effect::new(move || {
        app.changed.track();
        app.tree.track();
        let (Some(project), Some(asked)) = (app.project(), input.get()) else { return answers.set(Vec::new()) };
        spawn_local(async move {
            let result = ask(project, asked.clone()).await;
            if input.try_get_untracked().flatten() != Some(asked) {
                return;
            }
            match result {
                Ok(found) => answers.set(found),
                Err(error) => app.report(error),
            }
        });
    });
    answers
}

#[component]
fn Backlinks() -> impl IntoView {
    let app = use_app();
    let path = move || {
        app.session.with(|session| session.focused().map(|pane| pane.path.clone())).filter(|path| !path.is_empty())
    };
    let mentions = use_answers(path, |project, path| async move { project.backlinks(&path).await });
    view! {
        <section>
            <h2>"Linked from"</h2>
            <Mentions mentions empty="No other note links to this document." />
        </section>
    }
}

#[component]
fn Tags() -> impl IntoView {
    let app = use_app();
    let tags = use_answers(move || app.workspace.get(), |project, _| async move { project.tags().await });
    let uses = use_answers(move || app.tag.get(), |project, tag| async move { project.tagged(&tag).await });
    let tag = move |tag: TagCount| {
        let name = StoredValue::new(tag.name.clone());
        let is_chosen = move || app.tag.with(|chosen| *chosen == Some(name.get_value()));
        view! {
            <button type="button" class="tag-button" class:active=is_chosen on:click=move |_| app.tag.set(Some(name.get_value()))>
                {format!("#{}", tag.name)} <small>{tag.count}</small>
            </button>
        }
    };
    view! {
        <section>
            <h2>"Tags"</h2>
            <div class="tag-cloud">{move || tags.get().into_iter().map(tag).collect_view()}</div>
            <Show when=move || tags.with(Vec::is_empty)>
                <p class="panel-hint">"Write #exam in a note to tag it."</p>
            </Show>
            {move || app.tag.get().map(|tag| view! {
                <div class="tag-uses">
                    <h3>{format!("#{tag}")}</h3>
                    <IconButton glyph=Glyph::Close label="Close" press=move |_| app.tag.set(None) />
                </div>
                <Mentions mentions=uses empty="No note uses this tag any more." />
            })}
        </section>
    }
}

#[component]
fn Mentions(mentions: RwSignal<Vec<Mention>>, empty: &'static str) -> impl IntoView {
    let app = use_app();
    let item = move |mention: Mention| {
        let (path, line) = (mention.path.clone(), mention.line);
        view! {
            <li>
                <button type="button" on:click=move |_| app.open_at(&path, Some(Jump::Place(Place::Line(line))))>
                    <strong>{model::file::file_stem(&mention.path).to_owned()}</strong>
                    <span>{mention.snippet}</span>
                </button>
            </li>
        }
    };
    view! {
        <ul class="mentions">{move || mentions.get().into_iter().map(item).collect_view()}</ul>
        <Show when=move || mentions.with(Vec::is_empty)>
            <p class="panel-hint">{empty}</p>
        </Show>
    }
}
