//! The words in a picture, to be selected and found (Swift: SelectableImageView.swift).

use super::PictureDocument;
use leptos::{prelude::*, task::spawn_local};
use model::{app::ErrorCode, pdf::TextLine};

impl PictureDocument {
    /// Recognises the words once the picture is there, and again when it has changed.
    pub(super) fn keep_reading(self, version: RwSignal<usize>) {
        Effect::new(move || {
            let (path, version_now) = (self.path.get(), version.get());
            self.lines.set(Vec::new());
            if path.is_empty() || self.natural.with(|size| size.0 == 0.0) {
                return;
            }
            spawn_local(async move {
                // Without the program for it, a picture is still worth looking at.
                let lines = self.project.recognize(&path, 0).await.unwrap_or_default();
                let is_same = self.path.try_get_untracked().as_ref() == Some(&path);
                if is_same && version.try_get_untracked() == Some(version_now) {
                    self.lines.set(lines);
                }
            });
        });
    }

    /// Looks again whenever the bar asks for something else.
    pub(super) fn keep_finding(self) {
        let find = self.find;
        let wanted = Memo::new(move |_| Some((self.path.get(), find.wanted()?)));
        Effect::new(move || {
            find.problem.set(None);
            self.matches.set(Vec::new());
            let Some(now) = wanted.get() else { return find.total.set(Some(0)) };
            find.total.set(None);
            spawn_local(async move {
                let (path, (query, options)) = &now;
                let result = self.project.pdf_search(path, query, *options, Some(0)).await;
                if wanted.try_with_untracked(|wanted| wanted.as_ref() == Some(&now)) != Some(true) {
                    return;
                }
                let matches = match result {
                    Ok(found) => found.matches,
                    Err(error) => {
                        match error.code {
                            ErrorCode::Invalid => find.problem.set(Some(error.message)),
                            _ => self.app.report(error),
                        }
                        Vec::new()
                    }
                };
                let goal = self.goal.try_update_value(Option::take).flatten().unwrap_or(0);
                find.current.set(goal.min(matches.len().saturating_sub(1)));
                find.total.set(Some(matches.len()));
                self.matches.set(matches);
            });
        });
    }

    /// Shows a match that a search in all files has found.
    pub(super) fn go_to_match(self, query: String, nth: usize) {
        let is_known = self.find.is_open.get_untracked() && self.find.query.with_untracked(|known| *known == query);
        if is_known && self.matches.with_untracked(|matches| nth < matches.len()) {
            return self.find.current.set(nth);
        }
        self.goal.set_value(Some(nth));
        self.find.query.set(query);
        self.find.show();
    }

    pub fn step_match(self, by: isize) {
        self.find.step(by);
    }
}

/// The words lie invisibly on top of the picture, where the pointer can select them.
#[component]
pub fn PictureText(picture: PictureDocument) -> impl IntoView {
    let view_box = move || {
        let (width, height) = picture.natural.get();
        format!("0 0 {width} {height}")
    };
    let matches = move || {
        let current = picture.find.current.get();
        let area = |(index, found): (usize, model::pdf::PageMatch)| {
            let class = if index == current { "match current" } else { "match" };
            let bounds = found.bounds;
            view! { <rect class=class x=bounds.x y=bounds.y width=bounds.width height=bounds.height /> }
        };
        picture.matches.get().into_iter().enumerate().map(area).collect_view()
    };
    view! {
        <svg class="picture-text" viewBox=view_box>
            {matches}
            {move || picture.lines.get().iter().map(line).collect_view()}
        </svg>
    }
}

fn line(line: &TextLine) -> impl IntoView + use<> {
    let bounds = line.words.iter().map(|word| word.bounds).reduce(|all, word| all.union(&word))?;
    // The letters below the line take about a fifth of its height.
    let baseline = bounds.y + bounds.height * 0.8;
    Some(view! {
        <text x=bounds.x y=baseline font-size=bounds.height textLength=bounds.width lengthAdjust="spacingAndGlyphs">
            {line.text()}
            "\n"
        </text>
    })
}
