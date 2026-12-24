//! What a question about each kind of document is made of.

use crate::{api, browser, state::OpenDocument};
use leptos::prelude::*;
use model::{
    ask::{Excerpt, Question},
    file::file_name,
    session::MarkdownMode,
};

pub struct Source {
    pub question: Question,
    pub read: Read,
    /// What to say when there is no text at all.
    pub empty: &'static str,
}

pub enum Read {
    /// The text is already here.
    Known(Excerpt),
    /// The server reads the text around a page or of a chapter.
    Around { project: api::Project, path: String, place: usize, location: Option<String> },
}

impl Read {
    pub async fn excerpt(self, room: usize) -> api::Result<Excerpt> {
        match self {
            Self::Known(excerpt) => Ok(excerpt),
            Self::Around { project, path, place, location } => {
                let excerpt = project.excerpt(&path, place, room).await?;
                Ok(Excerpt { location: location.or(excerpt.location), ..excerpt })
            }
        }
    }
}

impl Source {
    /// `None` for the graph, which has no text.
    pub fn of(document: OpenDocument) -> Option<Self> {
        untrack(|| match document {
            OpenDocument::Pdf(viewer) => {
                let path = viewer.document.path.get();
                let pages = viewer.selected_text();
                // The selection can be pages away from the one in view.
                let place = pages.first().map_or_else(|| viewer.view.with(|view| view.page), |page| page.page);
                let selection = pages.iter().map(|page| page.text.as_str()).collect::<Vec<_>>().join("\n\n");
                let selection_location =
                    pages.first().zip(pages.last()).map(|(first, last)| match first.page == last.page {
                        true => format!("page {}", first.page + 1),
                        false => format!("pages {}–{}", first.page + 1, last.page + 1),
                    });
                let question = Question {
                    file_name: file_name(&path).to_owned(),
                    position: Some(format!("page {}", place + 1)),
                    selection,
                    selection_location,
                };
                let read = Read::Around { project: viewer.document.project, path, place, location: None };
                Some(Self { question, read, empty: "No text found in this PDF." })
            }
            OpenDocument::Book(book) => {
                let path = book.path.get();
                let place = book.chapter.get();
                // Books often start with a cover, so a chapter's title says more than its number.
                let title = book.chapter_title().split_whitespace().collect::<Vec<_>>().join(" ");
                let location = (!title.is_empty()).then(|| format!("section \"{title}\""));
                let question = Question {
                    file_name: file_name(&path).to_owned(),
                    selection: book.selected_text().unwrap_or_default(),
                    selection_location: location.clone(),
                    ..Default::default()
                };
                let read = Read::Around { project: book.app.project()?, path, place, location };
                Some(Self { question, read, empty: "No text found in this chapter." })
            }
            OpenDocument::Picture(picture) => {
                let path = picture.path.get();
                let selection = browser::selected_text().unwrap_or_default();
                let question = Question { file_name: file_name(&path).to_owned(), selection, ..Default::default() };
                let read = Read::Around { project: picture.app.project()?, path, place: 0, location: None };
                Some(Self { question, read, empty: "No text found in this image." })
            }
            OpenDocument::Note(editor) => {
                let path = editor.document.path.get();
                let text = editor.document.text.get();
                let selection = match editor.document.mode() {
                    MarkdownMode::Read => browser::selected_text().unwrap_or_default(),
                    MarkdownMode::Edit => text[editor.selection()].to_owned(),
                };
                let question = Question { file_name: file_name(&path).to_owned(), selection, ..Default::default() };
                let read = Read::Known(Excerpt { text, location: None, name: "the whole file".into() });
                Some(Self { question, read, empty: "This file has no text yet." })
            }
        })
    }
}
