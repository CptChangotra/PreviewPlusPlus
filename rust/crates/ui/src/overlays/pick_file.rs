//! Chooses a file of a certain kind from the workspace.

use super::palette::{Choice, Palette};
use crate::state::{Answer, use_app};
use leptos::prelude::*;
use model::{
    document::DocumentKind,
    file::{FileNode, parent_of},
};
use std::sync::Arc;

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
                        title: file.name.clone(),
                        detail: parent_of(&file.path).to_owned(),
                        hint: String::new(),
                        choose: Arc::new(move || chosen(path.clone())),
                    }
                })
                .collect::<Vec<_>>()
        })
    });
    view! { <Palette label=format!("Choose a {}", kind.label()) query choices empty="There is no such file in this workspace." /> }
}
