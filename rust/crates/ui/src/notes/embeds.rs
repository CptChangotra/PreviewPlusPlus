//! Puts small viewers in the places of a note where PDFs are embedded.
//!
//! Swift: EmbeddedPDFWebBridge.swift, activePDFBlocks in MarkdownEditorCoordinator.swift

use super::{editing::Change, editor::Editor, links::open};
use crate::{
    browser::closest,
    pdf::{EmbedAction, EmbeddedPdf, Remembered},
};
use leptos::{mount::mount_to, prelude::*};
use model::{pdf::PdfEmbed, session::MarkdownMode};
use std::{any::Any, collections::HashMap, ops::Range};
use wasm_bindgen::JsCast;
use web_sys::{Element, EventTarget, HtmlElement};

/// The file and the page it begins with.
type Name = (String, usize);

#[derive(Clone, Copy)]
pub struct Embeds {
    viewers: StoredValue<Vec<Viewer>, LocalStorage>,
    /// What to go on with when a viewer comes back.
    left: StoredValue<HashMap<Name, Remembered>>,
    /// Viewers live as long as the note, not only until it is drawn again.
    owner: StoredValue<Option<Owner>>,
}

struct Viewer {
    place: HtmlElement,
    owner: Owner,
    /// Takes the viewer from the page when it is dropped.
    _handle: Box<dyn Any>,
}

impl Drop for Viewer {
    /// Others may still hold the owner. Its state is wanted now, for the viewer that comes next.
    fn drop(&mut self) {
        self.owner.cleanup();
    }
}

/// Whether something happens within an embedded PDF, where the note has no say.
pub fn is_in_embed(target: Option<EventTarget>) -> bool {
    closest(target, ".embedded-pdf").is_some()
}

impl Embeds {
    pub fn new() -> Self {
        Self {
            viewers: StoredValue::new_local(Vec::new()),
            left: StoredValue::default(),
            owner: StoredValue::new(Owner::current()),
        }
    }

    /// Follows what is on the page now: some places are gone, others are new.
    pub fn settle(self, editor: Editor, root: &HtmlElement) {
        // Ending a viewer remembers its state here, so none is ended while the list is in use.
        let Some(viewers) = self.viewers.try_update_value(std::mem::take) else { return };
        let (mut kept, gone): (Vec<_>, Vec<_>) = viewers.into_iter().partition(|viewer| viewer.place.is_connected());
        drop(gone);
        let Ok(places) = root.query_selector_all(".pdf-embed") else { return };
        let places = (0..places.length()).filter_map(|index| places.get(index)?.dyn_into::<HtmlElement>().ok());
        for place in places {
            if !kept.iter().any(|viewer| viewer.place == place) {
                kept.extend(self.show(editor, place));
            }
        }
        self.viewers.set_value(kept);
    }

    fn show(self, editor: Editor, place: HtmlElement) -> Option<Viewer> {
        let source = place.get_attribute("data-source")?;
        let number = |name| place.get_attribute(name)?.parse::<u32>().ok();
        let embed = PdfEmbed { page: number("data-page")? as usize, height: number("data-height")? };
        let path = place.query_selector("a.embed").ok()??.get_attribute("data-path")?;
        let name = (path.clone(), embed.page);
        let before = self.left.with_value(|left| left.get(&name).cloned());
        let (app, project) = (editor.document.app, editor.document.project);
        place.set_inner_html("");
        let own_place = place.clone();
        let view = move || {
            let leave = Callback::new(move |state| {
                self.left.try_update_value(|left| left.insert(name.clone(), state));
            });
            let (file, written) = (path.clone(), source.clone());
            let place = StoredValue::new_local(own_place);
            let act = Callback::new(move |action| {
                place.with_value(|place| editor.act_on_embed(place, &file, &written, action));
            });
            view! { <EmbeddedPdf app project path source embed before leave act /> }
        };
        let owner = self.owner.get_value()?.child();
        let handle = owner.with(|| mount_to(place.clone(), view));
        Some(Viewer { place, owner, _handle: Box::new(handle) })
    }
}

impl Editor {
    fn act_on_embed(self, place: &HtmlElement, path: &str, source: &str, action: EmbedAction) {
        let is_reading = untrack(|| self.document.mode()) == MarkdownMode::Read;
        match action {
            EmbedAction::Open => open(self.document, path, None, false),
            EmbedAction::Resize(height) if !is_reading => {
                if let Some(range) = self.range_of_embed(place, source) {
                    self.resize_embed(range, source, height);
                }
            }
            EmbedAction::Resize(_) => {}
            EmbedAction::EditSource => {
                let Some(range) = self.range_of_embed(place, source) else { return };
                if is_reading {
                    let edit = |view: &mut model::session::ViewState| view.markdown_mode = MarkdownMode::Edit;
                    self.document.app.update_view(self.document.pane, edit);
                }
                self.show(range);
            }
        }
    }

    fn resize_embed(self, range: Range<usize>, source: &str, height: u32) {
        let text = PdfEmbed::resized(source, height);
        self.know_resized_embed(source, &text, height);
        let selection = self.selection();
        let grown = text.len() as isize - range.len() as isize;
        // The cursor stays at its letter, whether the text in front of it grows or not.
        let moved =
            |position: usize| if position >= range.end { position.saturating_add_signed(grown) } else { position };
        let selection = moved(selection.start)..moved(selection.end);
        self.make_unseen(Change { range, text, selection }, false);
        self.refresh();
    }

    /// Where the source of a viewer stands in the note.
    fn range_of_embed(self, place: &HtmlElement, source: &str) -> Option<Range<usize>> {
        let start = match self.start_of_block(place) {
            Some(start) => start,
            // Reading, there are no lines, but every embedded file is there.
            None => {
                let page = self.page.get_untracked()?;
                let embeds = page.query_selector_all(".pdf-embed").ok()?;
                let embeds = (0..embeds.length()).filter_map(|index| embeds.get(index)?.dyn_into::<Element>().ok());
                let same = embeds.filter(|embed| embed.get_attribute("data-source").as_deref() == Some(source));
                let nth = same.take_while(|embed| !embed.is_same_node(Some(place))).count();
                self.document.text.with_untracked(|text| text.match_indices(source).nth(nth).map(|(at, _)| at))?
            }
        };
        let range = start..start + source.len();
        self.document.text.with_untracked(|text| text.get(range.clone()) == Some(source)).then_some(range)
    }
}
