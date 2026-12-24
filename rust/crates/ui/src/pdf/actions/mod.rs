//! What tools, menus and buttons do to the document
//! (Swift: WorkspaceSessionController+PDFAnnotations.swift, WorkspaceSessionController+PDFText.swift).
//!
//! This file takes tools in hand and puts them away.

mod changes;
mod exports;
mod marks;
mod pictures;
mod signatures;
mod words;
mod writing;

pub use exports::WHAT_IS_LEFT;
pub use pictures::{LoosePicture, PictureChange};

use super::{geometry::selection::SelectedPage, tools::Tool, viewer::Viewer};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, InkColor, MarkupStyle};

impl Viewer {
    /// Takes a tool in hand, or puts it away if it already is. Tools that place something ask for it first.
    pub fn choose(self, tool: Tool) {
        if !self.may_change() {
            return;
        }
        // The first click on "Text Box" ends writing and keeps the tool.
        if tool == Tool::TextBox && self.is_writing_in_box() {
            return self.finish_editing(true);
        }
        // With words already selected, marking them is what was meant.
        if let (Tool::Markup(style), true) = (tool, self.selection.with_untracked(Option::is_some)) {
            self.mark_selection(style, self.color.get_untracked());
            return self.arm(tool);
        }
        if self.tool.get_untracked() == Some(tool) {
            return self.put_tool_away();
        }
        match tool {
            Tool::Picture => self.pick_picture(),
            Tool::Signature => self.sign(),
            _ => self.arm(tool),
        }
    }

    /// Says why, if the document cannot be changed.
    pub(super) fn may_change(self) -> bool {
        if self.document.is_locked() {
            self.app.fail("This PDF is read-only or locked.");
        }
        !self.document.is_locked()
    }

    pub(super) fn arm(self, tool: Tool) {
        if tool != Tool::TextBox || !self.is_writing_in_box() {
            self.finish_editing(true);
        }
        self.finish_crop();
        self.selection.set(None);
        if !matches!(tool, Tool::Picture | Tool::Signature) {
            self.picture.set(None);
        }
        if tool != Tool::TextBox && self.selected_boxes_untracked() == 0 {
            self.selected.update(Vec::clear);
        }
        self.tool.set(Some(tool));
        self.app.tell(match tool {
            Tool::Redact => "Drag over sensitive content, then export a redacted copy.".to_owned(),
            Tool::Eraser => "Eraser — click or drag ink strokes (Alt swaps mode • Esc to exit)".to_owned(),
            Tool::Picture => "Click on PDF page to place image (Esc to cancel)".to_owned(),
            Tool::Signature => "Click anywhere on the PDF page to sign (Esc to exit)".to_owned(),
            _ if tool.has_color() => format!("{} (Esc to exit • Alt+↑/↓ color)", tool.label()),
            _ => format!("{} (Esc to exit)", tool.label()),
        });
    }

    fn selected_boxes_untracked(self) -> usize {
        untrack(|| self.selected_boxes()).len()
    }

    pub fn put_tool_away(self) {
        self.finish_ink();
        self.finish_editing(true);
        self.tool.set(None);
        self.picture.set(None);
        self.drafts.update(Vec::clear);
    }

    /// Escape: what is open closes first, then everything goes back to reading.
    pub fn step_back(self) {
        if self.cancel_gesture() || self.cancel_crop() {
            return;
        }
        let selected = untrack(|| self.selected_annotation());
        let is_alone = selected.is_some_and(|selected| {
            matches!(selected.shape, AnnotationShape::Note { .. } | AnnotationShape::Picture { .. })
        });
        if is_alone {
            return self.selected.update(Vec::clear);
        }
        let is_busy = self.tool.with_untracked(Option::is_some)
            || self.editing.with_untracked(Option::is_some)
            || self.selection.with_untracked(Option::is_some)
            || self.selected.with_untracked(|selected| !selected.is_empty());
        if is_busy {
            self.put_tool_away();
            self.selection.set(None);
            self.selected.update(Vec::clear);
        } else {
            self.find.close();
        }
    }

    /// Changes the colour of what is drawn next, and of a selected drawing.
    pub fn choose_color(self, color: InkColor) {
        self.color.set(color);
        self.recolor_selected(color);
    }

    /// Goes through the colours with the arrow keys. Returns whether the tool in hand has any.
    pub fn step_color(self, by: isize) -> bool {
        match self.tool.get_untracked() {
            None | Some(Tool::TextBox) => self.step_text_color(by),
            Some(tool) if tool.has_color() => {
                let color = self.color.get_untracked().step(by);
                self.choose_color(color);
                self.app.tell(format!("{} • Color: {}", tool.label(), color.label()));
                true
            }
            Some(_) => false,
        }
    }

    /// The page the reader is at.
    pub fn page(self) -> usize {
        self.view.with(|view| view.page)
    }
}

/// Lines and strikes are always black.
const fn color_of(style: MarkupStyle, color: InkColor) -> InkColor {
    match style {
        MarkupStyle::Highlight => color,
        MarkupStyle::Underline | MarkupStyle::Strikethrough => InkColor::Black,
    }
}
