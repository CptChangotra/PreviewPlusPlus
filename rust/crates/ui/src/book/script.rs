//! What `book.js` offers, and what it tells.

use serde::{Deserialize, Serialize};
use uuid::Uuid;
use wasm_bindgen::prelude::*;

#[wasm_bindgen(module = "/js/book.js")]
extern "C" {
    type Reader;
    #[wasm_bindgen(constructor)]
    fn new(frame: &web_sys::HtmlIFrameElement, tell: &Closure<dyn Fn(String) -> bool>) -> Reader;
    #[wasm_bindgen(method)]
    fn close(this: &Reader);
    #[wasm_bindgen(method)]
    fn apply(this: &Reader, setup: &str);
    #[wasm_bindgen(method, js_name = goToFragment)]
    fn go_to_fragment(this: &Reader, name: &str);
    #[wasm_bindgen(method, js_name = returnTo)]
    fn return_to(this: &Reader, target: &str);
    #[wasm_bindgen(method, js_name = tellPlace)]
    fn tell_place(this: &Reader);
    #[wasm_bindgen(method, js_name = showWords)]
    fn show_words(this: &Reader, words: &str, nth: usize);
    #[wasm_bindgen(method, js_name = showMark)]
    fn show_mark(this: &Reader, id: &str) -> bool;
    #[wasm_bindgen(method, js_name = scrollWith)]
    fn scroll_with(this: &Reader, key: &str, alt: bool) -> bool;
    #[wasm_bindgen(method, js_name = selectedText)]
    fn selected_text(this: &Reader) -> String;
    #[wasm_bindgen(method, js_name = takeSelection)]
    fn take_selection(this: &Reader) -> Option<String>;
}

/// Everything that belongs on the page besides the book itself.
#[derive(Serialize)]
pub struct Setup {
    pub style: String,
    /// Changes whenever the lines break elsewhere.
    pub layout: String,
    /// What the controls above the page cover, in pixels.
    pub inset: f64,
    /// Where to scroll to. `None` stays.
    pub target: Option<Target>,
    pub marks: Vec<PageMark>,
    /// The kind of mark that the next selection becomes.
    pub tool: Option<model::book::MarkKind>,
}

/// The first of these that can be found.
#[derive(Serialize)]
pub struct Target {
    pub scrolled: Option<f64>,
    pub address: Option<String>,
    pub ratio: f64,
}

#[derive(Serialize)]
pub struct PageMark {
    pub id: Uuid,
    pub kind: model::book::MarkKind,
    pub background: &'static str,
    pub line: &'static str,
    pub start: String,
    pub end: String,
    pub quote: String,
}

/// Marked words, and where they start and end.
#[derive(Debug, Deserialize)]
pub struct Passage {
    pub start: String,
    pub end: String,
    pub quote: String,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Message {
    /// The reader has scrolled.
    Place {
        address: Option<String>,
        scrolled: f64,
        ratio: f64,
    },
    /// Words were selected with a tool in hand.
    Passage(Passage),
    /// A mark was clicked.
    Mark {
        id: Uuid,
    },
    /// A link leads to another place in this chapter, and the page is about to go there.
    Jump,
    /// A link to another part of the book.
    Link {
        path: String,
        fragment: String,
    },
    Website {
        address: String,
    },
}

/// A chapter that has been loaded.
pub struct OpenPage {
    reader: Reader,
    /// Lives as long as the page can call it.
    _tell: Closure<dyn Fn(String) -> bool>,
}

impl OpenPage {
    /// `hear` answers whether it has taken care of the message.
    pub fn new(frame: &web_sys::HtmlIFrameElement, hear: impl Fn(Message) -> bool + 'static) -> Self {
        let tell = Closure::new(move |message: String| serde_json::from_str(&message).is_ok_and(&hear));
        Self { reader: Reader::new(frame, &tell), _tell: tell }
    }

    pub fn apply(&self, setup: &Setup) {
        if let Ok(setup) = serde_json::to_string(setup) {
            self.reader.apply(&setup);
        }
    }

    pub fn go_to_fragment(&self, name: &str) {
        self.reader.go_to_fragment(name);
    }

    pub fn go_to(&self, target: &Target) {
        if let Ok(target) = serde_json::to_string(target) {
            self.reader.return_to(&target);
        }
    }

    /// Says at once where the reader is, instead of a moment after the last scrolling.
    pub fn tell_place(&self) {
        self.reader.tell_place();
    }

    pub fn show_words(&self, words: &str, nth: usize) {
        self.reader.show_words(words, nth);
    }

    /// Whether the mark is on this page.
    pub fn show_mark(&self, id: Uuid) -> bool {
        self.reader.show_mark(&id.to_string())
    }

    /// Whether the key scrolls.
    pub fn scroll_with(&self, key: &str, alt: bool) -> bool {
        self.reader.scroll_with(key, alt)
    }

    pub fn selected_text(&self) -> Option<String> {
        Some(self.reader.selected_text()).filter(|text| !text.is_empty())
    }

    /// The selected words. They are not selected any more then.
    pub fn take_selection(&self) -> Option<Passage> {
        serde_json::from_str(&self.reader.take_selection()?).ok()
    }
}

impl Drop for OpenPage {
    fn drop(&mut self) {
        self.reader.close();
    }
}
