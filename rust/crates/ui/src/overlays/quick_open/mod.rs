//! Files and commands by name.

mod fuzzy;

use super::palette::{Choice, Palette};
use crate::{commands::Command, state::use_app};
use fuzzy::score;
use leptos::prelude::*;
use model::file::{FileNode, parent_of};
use std::sync::Arc;

const MAX_CHOICES: usize = 50;

#[component]
pub fn QuickOpen() -> impl IntoView {
    let app = use_app();
    let query = RwSignal::new(String::new());
    let files = app.tree.with_untracked(|tree| tree.iter().flat_map(FileNode::files).cloned().collect::<Vec<_>>());
    let choices = Memo::new(move |_| {
        let query = query.get();
        let mut found: Vec<(i32, Choice)> = Vec::new();
        for file in &files {
            // A match in the name is worth more than one in the folder.
            let score = score(&query, &file.name).map(|score| score + 10).or_else(|| score(&query, &file.path));
            let Some(score) = score else { continue };
            let path = file.path.clone();
            let choice = Choice {
                title: file.name.clone(),
                detail: parent_of(&file.path).to_owned(),
                hint: String::new(),
                choose: Arc::new(move || app.open(&path)),
            };
            found.push((score, choice));
        }
        for command in Command::ALL {
            // Commands only join in once something was typed. The list starts with files.
            let Some(score) = score(&query, command.label()).filter(|_| !query.is_empty()) else { continue };
            let choice = Choice {
                title: command.label().to_owned(),
                detail: "Command".to_owned(),
                hint: command.keys().label(),
                // The palette is still closing. A command may open the next overlay.
                choose: Arc::new(move || request_animation_frame(move || command.run(app))),
            };
            found.push((score, choice));
        }
        found.sort_by_key(|(score, _)| -score);
        found.into_iter().take(MAX_CHOICES).map(|(_, choice)| choice).collect::<Vec<_>>()
    });
    view! { <Palette label="Open a file or run a command" query choices empty="Nothing has that name." /> }
}
