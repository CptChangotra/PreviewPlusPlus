//! The block that is the cursor outside of Insert mode. Browsers only have the thin one.
//!
//! Swift: drawBlockCursor in VimTextView.swift, CursorBlink.swift

use super::Sheet;
use crate::notes::editor::Editor;
use leptos::prelude::*;
use wasm_bindgen::prelude::*;

#[wasm_bindgen(module = "/js/vim.js")]
extern "C" {
    /// Lies on the letter between two positions of the editor, or hides without one.
    #[wasm_bindgen(js_name = placeBlock)]
    fn place_block(block: &web_sys::HtmlElement, editor: &web_sys::HtmlElement, start: &[u32], end: &[u32]);
    #[wasm_bindgen(js_name = hideBlock)]
    fn hide_block(block: &web_sys::HtmlElement);
}

#[component]
pub fn BlockCursor(editor: Editor) -> impl IntoView {
    let size = editor.size();
    Effect::new(move |_| {
        // Text wraps elsewhere in a wider window, and pictures push it down once they are there.
        size.track();
        editor.vim_mode();
        editor.place_block();
    });
    view! { <div class="vim-block" aria-hidden="true" node_ref=editor.vim.block></div> }
}

impl Editor {
    /// The letter that the block lies on.
    pub fn vim_block(self) -> Option<usize> {
        // While something is being typed, this is asked with every key.
        self.takes_commands().then(|| self.vim.vim.with_value(|vim| vim.block(&Sheet::of(self))))?
    }

    /// Called whenever something was drawn or the cursor went elsewhere.
    pub fn place_block(self) {
        let (Some(block), Some(host)) = (self.vim.block.get_untracked(), self.element()) else { return };
        match self.vim_block() {
            Some(start) => {
                let end = self.document.text.with_untracked(|text| vim::after_letter(text, start));
                block.class_list().toggle_with_force("hollow", !self.has_focus()).ok();
                place_block(&block, &host, &self.place_of(start), &self.place_of(end));
            }
            None => hide_block(&block),
        }
    }
}
