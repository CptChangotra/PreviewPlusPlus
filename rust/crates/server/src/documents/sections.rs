//! The words of every page of a PDF, chapter of a book, or of a picture.

use super::{Documents, recognizing::text_of};
use crate::projects::Project;
use epub::EpubFile;
use library::{read_bytes, version_of};
use model::document::DocumentKind;
use pdf::PdfFile;
use std::{path::Path, sync::Arc};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Section {
    Text(String),
    /// Nobody has read it yet.
    Scan,
}

pub struct Sections {
    pub sections: Vec<Section>,
    /// Some PDFs do not want their text to be copied.
    pub can_copy: bool,
}

/// What is remembered about a file.
#[derive(Clone, Debug, Default)]
pub struct KnownText {
    /// Scanned pages have none.
    texts: Vec<Option<String>>,
    can_copy: bool,
    /// Under which the text of the scans is kept.
    version: model::document::FileVersion,
}

impl Documents {
    pub(super) fn sections(&self, project: &Project, path: &str, kind: DocumentKind) -> Sections {
        let Ok(real) = project.folder.existing(path) else {
            return Sections { sections: Vec::new(), can_copy: false };
        };
        let known = self.texts.get(&real, || read(project, path, &real, kind).unwrap_or_default());
        // Scans may have been recognised since the file was read.
        let section = |(page, text): (usize, &Option<String>)| match text {
            Some(text) => Section::Text(text.clone()),
            None => {
                self.recognized.load(&known.version, page).map_or(Section::Scan, |lines| Section::Text(text_of(&lines)))
            }
        };
        Sections { sections: known.texts.iter().enumerate().map(section).collect(), can_copy: known.can_copy }
    }

    /// The same without telling scans from empty pages.
    pub(super) fn texts(&self, project: &Project, path: &str, kind: DocumentKind) -> Vec<String> {
        let text = |section| match section {
            Section::Text(text) => text,
            Section::Scan => String::new(),
        };
        self.sections(project, path, kind).sections.into_iter().map(text).collect()
    }
}

fn read(project: &Project, path: &str, real: &Path, kind: DocumentKind) -> Option<KnownText> {
    if kind == DocumentKind::Epub {
        let mut book = EpubFile::open(real).ok()?;
        let texts =
            (0..book.book.chapters.len()).map(|chapter| book.chapter_text(chapter).ok().or(Some(String::new())));
        let texts = texts.collect();
        return Some(KnownText { texts, can_copy: true, ..KnownText::default() });
    }
    let bytes = read_bytes(&project.folder, path).ok()?;
    let version = version_of(&bytes);
    if kind == DocumentKind::Image {
        return Some(KnownText { texts: vec![None], can_copy: true, version });
    }
    let file = PdfFile::open(Arc::new(bytes)).ok()?;
    let page = |page| Some(text_of(&file.text(page).unwrap_or_default())).filter(|text| !text.trim().is_empty());
    let texts = (0..file.page_count()).map(page).collect();
    Some(KnownText { texts, can_copy: file.allows_copying(), version })
}
