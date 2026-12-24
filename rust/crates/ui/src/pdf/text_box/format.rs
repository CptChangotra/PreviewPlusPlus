//! Changing how text boxes look: the one being written, the selected ones or the next one.

use super::panel::{Change, Format};
use crate::pdf::{tools::Tool, viewer::Viewer};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, TextBoxStyle};

impl Viewer {
    /// What a new text box looks like.
    pub fn next_box_style(self) -> TextBoxStyle {
        let chosen = self.app.text_box_style.get();
        chosen.unwrap_or_else(|| self.app.settings.with(|settings| settings.text_box.style.clone()))
    }

    /// The styles that the panel shows, the one that counts most at the end.
    fn box_styles(self) -> Vec<TextBoxStyle> {
        let written = self.editing.with(|editing| match editing.as_ref().map(|editing| &editing.draft.shape) {
            Some(AnnotationShape::TextBox { style, .. }) => Some(style.clone()),
            _ => None,
        });
        if let Some(style) = written {
            return vec![style];
        }
        let selected: Vec<_> = self
            .selected_boxes()
            .into_iter()
            .filter_map(|draft| match draft.shape {
                AnnotationShape::TextBox { style, .. } => Some(style),
                _ => None,
            })
            .collect();
        if selected.is_empty() { vec![self.next_box_style()] } else { selected }
    }

    pub fn box_format(self) -> Format {
        Format {
            styles: Memo::new(move |_| self.box_styles()),
            apply: Callback::new(move |change: Change| self.restyle(&*change)),
            keep: Callback::new(move |()| self.keep_drafts()),
            notice: self.color_notice,
        }
    }

    fn restyle(self, change: &dyn Fn(&mut TextBoxStyle)) {
        if self.is_writing_in_box() {
            return self.editing.update(|editing| {
                if let Some(AnnotationShape::TextBox { style, .. }) = editing.as_mut().map(|e| &mut e.draft.shape) {
                    change(style);
                }
            });
        }
        let mut boxes = untrack(|| self.selected_boxes());
        if boxes.is_empty() {
            if self.tool.get_untracked() == Some(Tool::TextBox) {
                let mut style = untrack(|| self.next_box_style());
                change(&mut style);
                self.app.text_box_style.set(Some(style));
            }
            return;
        }
        if self.document.is_locked() {
            return;
        }
        for draft in &mut boxes {
            let AnnotationShape::TextBox { rect, text, style } = &mut draft.shape else { continue };
            let before = (style.font.clone(), style.size);
            change(style);
            // Other letters may need more room.
            if before != (style.font.clone(), style.size)
                && let Some((width, height)) = untrack(|| self.document.page_size(draft.page))
            {
                let needed = untrack(|| self.needed_height(style, text, rect.width));
                rect.height = rect.height.max(needed);
                *rect = rect.within(width, height);
            }
        }
        self.drafts.set(boxes);
    }

    /// Goes through the colours for text. Returns whether there is a box that they are for.
    pub(in crate::pdf) fn step_text_color(self, by: isize) -> bool {
        let is_armed = self.tool.get_untracked() == Some(Tool::TextBox);
        if self.document.is_locked()
            || !(is_armed || self.is_writing_in_box() || !untrack(|| self.selected_boxes()).is_empty())
        {
            return false;
        }
        let Some(color) = untrack(|| self.box_styles()).pop().map(|style| style.color) else { return false };
        let next = self.app.settings.with_untracked(|settings| settings.text_box.step_color(color, by));
        self.box_format().set_text_color(self.app, next);
        true
    }
}
