//! What tools and buttons do to the document.

use super::{
    placing::LoosePicture,
    tools::Tool,
    viewer::{Draft, Editing, Viewer},
};
use crate::{browser, overlays::SIGNATURE_ASPECT, state::Overlay};
use leptos::{prelude::*, task::spawn_local};
use model::{
    file::file_name,
    pdf::{AnnotationShape, InkColor, MarkupStyle, PdfEdit},
};
use std::sync::Arc;

impl Viewer {
    /// Takes a tool in hand, or puts it away if it already is.
    pub fn toggle_tool(self, tool: Tool) {
        if self.document.info.with_untracked(|info| info.as_ref().is_some_and(|info| info.read_only)) {
            return self.app.fail("This PDF is encrypted and can only be read.");
        }
        self.finish_ink();
        self.selected.set(None);
        if self.tool.get_untracked() == Some(tool) {
            return self.put_tool_away();
        }
        // With text already selected, marking it is what was meant.
        if let (Tool::Markup(style), true) = (tool, self.selection.with_untracked(Option::is_some)) {
            return self.mark_selection(style, self.color.get_untracked());
        }
        self.selection.set(None);
        self.picture.set(None);
        self.tool.set(Some(tool));
        if tool == Tool::Signature {
            self.app.show_overlay(Overlay::Signature(Arc::new(move |png| {
                self.picture.set(Some(LoosePicture { png, aspect: SIGNATURE_ASPECT }));
            })));
        }
    }

    pub fn put_tool_away(self) {
        self.finish_ink();
        self.tool.set(None);
        self.picture.set(None);
        self.draft.set(None);
    }

    pub fn mark_selection(self, style: MarkupStyle, color: InkColor) {
        for page in untrack(|| self.selected_text()) {
            let shape = AnnotationShape::Markup { style, lines: page.lines, text: page.text };
            self.document.edit(PdfEdit::AddAnnotation { page: page.page, color, shape });
        }
        self.selection.set(None);
    }

    pub fn add(self, draft: Draft) {
        self.document.edit(PdfEdit::AddAnnotation { page: draft.page, color: draft.color, shape: draft.shape });
    }

    /// Changes the selected annotation's colour, or the one of whatever is drawn next.
    pub fn choose_color(self, color: InkColor) {
        self.finish_ink();
        self.color.set(color);
        if let Some(annotation) = untrack(|| self.selected_annotation())
            && annotation.color != color
            && !matches!(annotation.shape, AnnotationShape::Picture { .. } | AnnotationShape::Other { .. })
        {
            self.document.edit(PdfEdit::UpdateAnnotation { id: annotation.id, color, shape: annotation.shape });
        }
    }

    pub fn delete_selected(self) {
        if let Some(id) = self.selected.get_untracked() {
            self.selected.set(None);
            self.document.edit(PdfEdit::RemoveAnnotations { ids: vec![id] });
        }
    }

    /// Opens the text of the selected annotation, if it has any that can be changed.
    pub fn edit_selected(self) {
        let Some(annotation) = untrack(|| self.selected_annotation()) else { return };
        if matches!(annotation.shape, AnnotationShape::Note { .. } | AnnotationShape::TextBox { .. }) {
            let draft = Draft { page: annotation.page, color: annotation.color, shape: annotation.shape };
            self.editing.set(Some(Editing { id: Some(annotation.id), draft }));
        }
    }

    /// Saves what was written, unless nothing was.
    pub fn finish_editing(self, editing: Editing) {
        self.editing.set(None);
        let is_empty = editing.draft.shape.text().trim().is_empty();
        let before = editing.id.as_ref().and_then(|id| {
            self.document.annotations.with_untracked(|all| all.iter().find(|annotation| annotation.id == *id).cloned())
        });
        match editing.id {
            None if is_empty => {}
            None => self.add(editing.draft),
            Some(id) if is_empty => self.document.edit(PdfEdit::RemoveAnnotations { ids: vec![id] }),
            Some(_) if before.is_some_and(|before| before.shape == editing.draft.shape) => {}
            Some(id) => {
                let Draft { color, shape, .. } = editing.draft;
                self.document.edit(PdfEdit::UpdateAnnotation { id, color, shape });
            }
        }
    }

    /// Turns the strokes drawn since the last pause into one annotation.
    pub fn finish_ink(self) {
        self.ink_pause.cancel();
        if let Some((page, strokes)) = self.ink.try_update_untracked(Option::take).flatten() {
            self.ink.notify();
            let color = self.color.get_untracked();
            self.add(Draft { page, color, shape: AnnotationShape::Ink { strokes, width: super::pointer::INK_WIDTH } });
        }
    }

    pub fn copy_selection(self) {
        let text = untrack(|| self.selected_text()).into_iter().map(|page| page.text).collect::<Vec<_>>().join("\n\n");
        browser::copy_text(&text);
        self.app.tell("Copied.");
    }

    /// A quote for a note, with a link that leads back to the page.
    pub fn copy_as_quote(self) {
        let pages = untrack(|| self.selected_text());
        let path = self.document.path.get_untracked();
        let quote =
            |page: &super::selection::SelectedPage| format!("> {}\n>\n> [[{path}#page={}]]", page.text, page.page + 1);
        browser::copy_text(&pages.iter().map(quote).collect::<Vec<_>>().join("\n\n"));
        self.app.tell("Copied. Paste it into a note.");
    }

    /// Prepares a question about the selection. Nothing is sent anywhere.
    pub fn ask(self) {
        let pages = untrack(|| self.selected_text());
        let Some(first) = pages.first() else { return };
        let text = pages.iter().map(|page| page.text.as_str()).collect::<Vec<_>>().join("\n\n");
        let path = self.document.path.get_untracked();
        browser::copy_text(&format!("Explain this from “{}”, page {}:\n\n{text}", file_name(&path), first.page + 1));
        self.app.tell("Your question is copied. Paste it into the chat site you use.");
    }

    /// Reads scanned pages, one after the other, starting with the one in view.
    pub fn recognize_text(self) {
        let (path, count) = (self.document.path.get_untracked(), untrack(|| self.document.page_count()));
        let first = self.view.with_untracked(|view| view.page);
        self.app.tell("Reading the pages. This takes a few seconds each.");
        let hold = self.app.hold("The text of scanned pages is still being read.");
        spawn_local(async move {
            let _hold = hold;
            let mut found = 0;
            for page in (first..count).chain(0..first) {
                let has_text = match self.document.project.pdf_text(&path, page).await {
                    Ok(lines) => !lines.is_empty(),
                    Err(error) => return self.app.report(error),
                };
                if has_text {
                    continue;
                }
                match self.document.project.recognize(&path, page).await {
                    Ok(lines) => {
                        found += usize::from(!lines.is_empty());
                        self.document.texts.update(|texts| drop(texts.insert(page, lines)));
                    }
                    Err(error) => return self.app.report(error),
                }
                if self.document.path.try_get_untracked().is_none() {
                    return;
                }
            }
            self.app.tell(match found {
                0 => "No page needed it, or nothing was found.".to_owned(),
                1 => "The text of one page can now be selected and searched.".to_owned(),
                found => format!("The text of {found} pages can now be selected and searched."),
            });
        });
    }
}
