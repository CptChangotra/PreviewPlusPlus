//! Boxes, pictures and HTML within the text. Only the server knows what they look like, because it
//! has the files and decides what is safe.

use super::Editor;
use crate::{browser::Debounce, notes::document::NoteDocument};
use leptos::{prelude::*, task::spawn_local};
use model::{markdown::RenderRequest, pdf::PdfEmbed};
use std::collections::{HashMap, HashSet};

/// So many are kept, also some that are gone from the text and may come back with undo.
const MAX_KEPT: usize = 400;

#[derive(Clone, Copy)]
pub struct Blocks {
    document: NoteDocument,
    /// The HTML by the source.
    pub known: RwSignal<HashMap<String, String>>,
    asked: StoredValue<HashSet<String>>,
}

impl Blocks {
    pub fn new(document: NoteDocument) -> Self {
        let blocks = Self { document, known: RwSignal::default(), asked: StoredValue::default() };
        let pause = Debounce::new(150);
        Effect::new(move |before: Option<()>| {
            // A picture may be there now, or no longer. Settings change how things look.
            document.app.tree.track();
            document.app.settings_saved.track();
            if before.is_some() {
                pause.run(move || blocks.renew());
            }
        });
        blocks
    }

    /// Asks for what was not asked for before.
    pub fn ask(self, sources: Vec<String>) {
        for source in sources {
            if self.asked.try_update_value(|asked| asked.insert(source.clone())) == Some(true) {
                self.fetch(source);
            }
        }
    }

    fn renew(self) {
        self.asked.get_value().into_iter().for_each(|source| self.fetch(source));
    }

    fn fetch(self, source: String) {
        let request = RenderRequest { path: self.document.path.get_untracked(), text: source.clone() };
        spawn_local(async move {
            // Without an answer the source stays, which is good enough. The note itself reports problems.
            let Ok(rendered) = self.document.project.render(&request).await else {
                self.asked.try_update_value(|asked| asked.remove(&source));
                return;
            };
            let is_news = |known: &HashMap<String, String>| known.get(&source) != Some(&rendered.html);
            if self.known.try_with_untracked(is_news) != Some(true) {
                return;
            }
            self.known.update(|known| {
                if known.len() >= MAX_KEPT {
                    self.document.text.with_untracked(|text| known.retain(|source, _| text.contains(source)));
                    self.asked.update_value(|asked| asked.retain(|source| known.contains_key(source)));
                }
                known.insert(source, rendered.html);
            });
        });
    }
}

impl Editor {
    /// Tells how a PDF looks with another height before the server says so, for a page that does not flicker.
    pub fn know_resized_embed(self, source: &str, new: &str, height: u32) {
        let known = self.blocks.known;
        let Some(html) = known.with_untracked(|known| known.get(source).cloned()) else { return };
        let attribute = |source: &str| format!("data-source=\"{}\"", highlight::to_html(source, &[]));
        let old_height =
            format!("data-height=\"{}\"", PdfEmbed::of(source.split_once('#').map(|(_, anchor)| anchor)).height);
        let html = html
            .replace(&attribute(source), &attribute(new))
            .replace(&old_height, &format!("data-height=\"{height}\""));
        known.update_untracked(|known| drop(known.insert(new.to_owned(), html)));
        self.blocks.ask(vec![new.to_owned()]);
    }
}
