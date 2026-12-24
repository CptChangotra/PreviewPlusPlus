//! What the menus do to rich text (Swift: `formatRTF`).

use super::Panel;
use crate::notes::{editing::Change, editor::Editor};
use leptos::prelude::*;
use model::document::DocumentKind;
use rtf::{Color, Style};
use std::sync::Arc;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RichFormat {
    Bold,
    Italic,
    Underline,
}

impl RichFormat {
    fn is_on(self, style: &Style) -> bool {
        match self {
            Self::Bold => style.bold,
            Self::Italic => style.italic,
            Self::Underline => style.underline,
        }
    }

    fn set(self, style: &mut Style, is_on: bool) {
        match self {
            Self::Bold => style.bold = is_on,
            Self::Italic => style.italic = is_on,
            Self::Underline => style.underline = is_on,
        }
    }
}

impl Editor {
    pub fn is_rich(self) -> bool {
        self.document.kind == DocumentKind::Rtf
    }

    /// How the first selected letter looks, or the next one that is typed.
    pub fn look_here(self) -> Arc<Style> {
        let selection = self.selection();
        self.document.text.with_untracked(|text| self.document.rich.look_at(text, &selection))
    }

    /// The first selected letter decides whether all of them get it or lose it.
    pub fn toggle_rich(self, format: RichFormat) {
        let is_on = !format.is_on(&self.look_here());
        self.change_look(move |style| format.set(style, is_on));
    }

    pub fn set_rich_color(self, color: Option<Color>) {
        self.change_look(move |style| style.color = color);
    }

    /// Without a selection, it is for what is typed next.
    pub fn change_look(self, change: impl Fn(&mut Style)) {
        if !untrack(|| self.document.is_writable()) {
            return;
        }
        let rich = self.document.rich;
        let selection = self.selection();
        if selection.is_empty() {
            let mut style = Style::clone(&self.look_here());
            change(&mut style);
            self.focus();
            rich.next.set_value(Some((selection.start, Arc::new(style))));
            return;
        }
        let look = rich.runs.with_untracked(|runs| runs.slice(selection.clone())).changed(change);
        let text = self.document.text.with_untracked(|text| text[selection.clone()].to_owned());
        self.rewrite(Change { range: selection.clone(), text, selection }, Some(look), false);
        self.focus();
        self.refresh();
    }

    pub fn show_rich_panel(self, panel: Panel) {
        self.document.rich.panel.update(|shown| *shown = (*shown != Some(panel)).then_some(panel));
    }
}
