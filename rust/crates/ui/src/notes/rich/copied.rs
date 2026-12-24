//! The look of what was copied last. The clipboard has the words, and if they come back, so does their look.

use rtf::Runs;
use std::cell::RefCell;

thread_local! {
    static COPIED: RefCell<Option<(String, Runs)>> = const { RefCell::new(None) };
}

pub fn remember(text: &str, look: Runs) {
    COPIED.set(Some((text.to_owned(), look)));
}

/// `None` for words that come from elsewhere.
pub fn look_of(text: &str) -> Option<Runs> {
    COPIED.with_borrow(|copied| {
        let (_, look) = copied.as_ref().filter(|(copied, _)| !text.is_empty() && copied == text)?;
        Some(look.clone())
    })
}
