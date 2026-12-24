//! Lists that the server keeps up to date, such as who links to a note.

use super::use_app;
use crate::api::{Project, Result};
use leptos::{prelude::*, task::spawn_local};

/// Asks the server again whenever files change or `input` does.
pub fn use_answers<I, T, F>(
    input: impl Fn() -> Option<I> + Send + Sync + 'static,
    ask: fn(Project, I) -> F,
) -> RwSignal<Vec<T>>
where
    I: Clone + PartialEq + Send + Sync + 'static,
    T: Send + Sync + 'static,
    F: Future<Output = Result<Vec<T>>> + 'static,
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
