//! Small formulas on buttons and in lists.

use wasm_bindgen::prelude::*;

#[wasm_bindgen(module = "/js/typeset.js")]
extern "C" {
    /// Draws the LaTeX in the `data-latex` of all elements below `root`.
    #[wasm_bindgen(js_name = drawPictures)]
    pub async fn draw_pictures(root: &web_sys::HtmlElement);
}
