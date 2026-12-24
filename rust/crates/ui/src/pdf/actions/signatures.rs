//! Signing pages with a signature that was drawn or imported.

use super::LoosePicture;
use crate::{
    browser::{self, choose_files},
    pdf::{tools::Tool, viewer::Viewer},
    state::Overlay,
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    file::file_stem,
    pdf::{NewSignature, SavedSignature},
};
use std::sync::Arc;

impl Viewer {
    /// Takes the latest signature in hand, or asks for the first one.
    pub(super) fn sign(self) {
        spawn_local(async move {
            match self.app.known_signatures().await.into_iter().next() {
                Some(latest) => self.sign_with(latest),
                None => self.draw_signature(),
            }
        });
    }

    pub fn draw_signature(self) {
        if self.may_change() {
            self.app.show_overlay(Overlay::Signature(Arc::new(move |new| self.keep_signature(new))));
        }
    }

    /// Uses a picture of a signature. Its background of plain paper goes away.
    pub fn import_signature(self) {
        if !self.may_change() {
            return;
        }
        choose_files("image/*", move |files| {
            let Some(file) = files.into_iter().next() else { return };
            let name = file_stem(&file.name()).to_owned();
            spawn_local(async move {
                match crate::api::read_signature(&file).await {
                    Ok(png) => self.keep_signature(NewSignature { name, png: browser::base64(&png) }),
                    Err(error) => self.app.fail(error.message),
                }
            });
        });
    }

    fn keep_signature(self, new: NewSignature) {
        spawn_local(async move {
            let saved = self.app.save_signature(new).await;
            self.sign_with(saved);
        });
    }

    pub fn toggle_signature(self, signature: SavedSignature) {
        if self.is_signing_with(&signature) { self.put_tool_away() } else { self.sign_with(signature) }
    }

    pub fn is_signing_with(self, signature: &SavedSignature) -> bool {
        let is_in_hand = |picture: &Option<LoosePicture>| {
            picture.as_ref().is_some_and(|picture| picture.signature == Some(signature.id))
        };
        self.tool.get() == Some(Tool::Signature) && self.picture.with(is_in_hand)
    }

    pub fn sign_with(self, signature: SavedSignature) {
        if !self.may_change() {
            return;
        }
        spawn_local(async move {
            let Some(size) = browser::picture_size(&browser::png_address(&signature.png)).await else {
                return self.app.fail("This signature cannot be read.");
            };
            self.picture.set(Some(LoosePicture { png: signature.png, size, signature: Some(signature.id) }));
            self.arm(Tool::Signature);
        });
    }
}
