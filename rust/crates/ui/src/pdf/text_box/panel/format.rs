//! What the controls show and change.

use crate::state::App;
use leptos::prelude::*;
use model::pdf::{Rgba, TextBoxSettings, TextBoxStyle};
use std::sync::Arc;
use uuid::Uuid;

pub type Change = Arc<dyn Fn(&mut TextBoxStyle) + Send + Sync>;

#[derive(Clone, Copy)]
pub struct Format {
    /// The styles of all boxes that it is about. The last one shows where only one can.
    pub styles: Memo<Vec<TextBoxStyle>>,
    /// Changes the look of all of them, each in its own way.
    pub apply: Callback<Change>,
    /// Ends a change that may have had many steps. It is one step for "Undo".
    pub keep: Callback<()>,
    /// Tells that a colour was changed because of another one.
    pub notice: RwSignal<Option<&'static str>>,
}

impl Format {
    pub fn change(self, change: Change) {
        self.preview(change);
        self.keep.run(());
    }

    /// Changes the look for now. `keep` follows.
    pub fn preview(self, change: Change) {
        self.apply.run(change);
    }

    pub fn shown(self) -> TextBoxStyle {
        self.styles.with(|styles| styles.last().cloned().unwrap_or_default())
    }

    /// What all boxes have in common, or `None` if they differ.
    pub fn common<T: PartialEq>(self, part: impl Fn(&TextBoxStyle) -> T) -> Option<T> {
        self.styles.with(|styles| {
            let mut parts = styles.iter().map(part);
            let first = parts.next()?;
            parts.all(|other| other == first).then_some(first)
        })
    }

    pub fn is_mixed(self) -> bool {
        self.styles.with(|styles| styles.iter().any(|style| !style.is_like(&styles[0])))
    }

    /// Colours the words. A fill that they would vanish on gives way.
    pub fn set_text_color(self, app: App, color: Rgba) {
        self.recolor(app, false, move |style| style.color = color);
    }

    /// Fills the boxes. Words that would vanish get another colour.
    pub fn set_fill(self, app: App, fill: Option<Rgba>) {
        self.recolor(app, true, move |style| style.fill = fill);
    }

    pub fn use_preset(self, app: App, style: TextBoxStyle) {
        self.recolor(app, true, move |known| *known = style.clone());
    }

    fn recolor(self, app: App, keeps_fill: bool, change: impl Fn(&mut TextBoxStyle) + Send + Sync + 'static) {
        let settings: TextBoxSettings = app.settings.with_untracked(|settings| settings.text_box.clone());
        // Several boxes get the same replacement.
        let chance = Uuid::new_v4().as_u128() as usize;
        self.notice.set(None);
        self.change(Arc::new(move |style| {
            change(style);
            if let Some(notice) = settings.untangle(style, keeps_fill, chance) {
                self.notice.set(Some(notice));
            }
        }));
    }
}
