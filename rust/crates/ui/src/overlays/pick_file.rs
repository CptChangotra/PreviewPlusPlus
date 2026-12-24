//! Chooses a file of a certain kind from the workspace.

use super::palette::{Choice, Hint, Palette, Scope};
use crate::{
    state::{Answer, use_app},
    widgets::Glyph,
};
use leptos::prelude::*;
use model::{
    document::DocumentKind,
    file::{FileNode, parent_of},
};
use std::sync::Arc;

const HINTS: &[Hint] = &[("↑↓", "Select"), ("↩", "Choose")];

#[component]
pub fn PickFile(kind: DocumentKind, chosen: Answer<String>) -> impl IntoView {
    let app = use_app();
    let query = RwSignal::new(String::new());
    let choices = Memo::new(move |_| {
        let wanted = query.get().to_lowercase();
        app.tree.with(|tree| {
            let files = tree.iter().flat_map(FileNode::files).filter(|file| file.kind() == Some(kind));
            let matching = files.filter(|file| file.path.to_lowercase().contains(&wanted));
            matching
                .map(|file| {
                    let (path, chosen) = (file.path.clone(), chosen.clone());
                    Choice {
                        glyph: Glyph::for_kind(kind),
                        title: file.name.clone(),
                        detail: parent_of(&file.path).to_owned(),
                        hint: String::new(),
                        tag: None,
                        choose: Arc::new(move |_| chosen(path.clone())),
                    }
                })
                .collect::<Vec<_>>()
        })
    });
    let name = untrack(|| app.current_workspace()).map(|workspace| workspace.name).unwrap_or_default();
    view! {
        <Palette
            scope=Signal::stored(Scope { name, ..Default::default() })
            placeholder=format!("Choose a {}…", kind.label())
            query
            choices
            empty="There is no such file in this workspace."
            hints=HINTS
        />
    }
}
