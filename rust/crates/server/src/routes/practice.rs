//! The workspace in which the tour takes place (Swift: TutorialFiles).

use super::{Shared, blocking};
use crate::error::Result;
use axum::{Json, extract::State};
use library::LibraryError;
use model::workspace::{Workspace, WorkspaceColor};
use std::path::Path;

const NAME: &str = "Practice";

const NOTES: &str = "# My Notes\n\nPaste a quote from the lecture below. See also [[Study Tips]].\n";
const TIPS: &str =
    "# Study Tips\n\n- Test your memory instead of rereading.\n- Space your reviews over several days.\n";
const LECTURE: [(&str, &[&str]); 2] = [
    (
        "How Memory Works",
        &[
            "Memory has three stages: encoding, storage and retrieval.",
            "",
            "Encoding turns what you see and hear into something the",
            "brain can keep. Paying attention makes it stronger.",
            "",
            "Storage holds it over time. Sleep helps new memories settle.",
        ],
    ),
    (
        "Remembering Better",
        &[
            "Retrieval practice means recalling an idea without looking.",
            "It builds memory better than rereading.",
            "",
            "Spacing your reviews over several days beats one long",
            "session the night before.",
        ],
    ),
];

/// Makes the practice workspace, or returns to it.
pub async fn open(State(app): Shared) -> Result<Json<Workspace>> {
    blocking(move || {
        let folder = app.config.documents.as_ref().unwrap_or(&app.config.data).join(NAME);
        write_files(&folder).map_err(LibraryError::from)?;
        Ok(Json(app.folder_workspace(&folder, NAME, WorkspaceColor::Ocean)?))
    })
    .await
}

/// What is there already is kept, with whatever was added to it.
fn write_files(folder: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(folder)?;
    let lecture = pdf::handout(&LECTURE).map_err(std::io::Error::other)?;
    let files = [
        ("My Notes.md", NOTES.as_bytes()),
        ("Study Tips.md", TIPS.as_bytes()),
        ("Lecture - How Memory Works.pdf", &lecture),
    ];
    for (name, content) in files {
        let path = folder.join(name);
        if !path.exists() {
            std::fs::write(path, content)?;
        }
    }
    Ok(())
}
