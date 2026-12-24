//! Hands pages to the browser's print dialog, or to the system's in the desktop app.
//!
//! Both print what is on the page. So the pages are put there, where only the printer sees them
//! (`95-print.css`), and stay a while: some browsers draw them after the dialog has closed.

use super::dom::{all, make, style};
use crate::browser::{self, PrintOrder};
use leptos::{prelude::*, task::spawn_local};
use std::time::Duration;
use web_sys::Element;

const TIME_TO_DRAW: Duration = Duration::from_mins(2);

/// The size of the paper is in points. Without one the printer's own is used.
pub fn print(pages: &[Element], paper: Option<(f64, f64)>, title: &str) {
    let page = document();
    let Some(body) = page.body() else { return };
    all(&body, ".print-sheets").iter().for_each(|old| old.remove());

    let sheets = make("div", "print-sheets");
    if let Some((width, height)) = paper {
        let rule = make("style", "");
        rule.set_text_content(Some(&format!("@page {{ size: {width}pt {height}pt; margin: 0; }}")));
        let _ = sheets.append_child(&rule);
    }
    for content in pages {
        let sheet = make("div", "print-sheet");
        if let Some((width, height)) = paper {
            style(&sheet, "width", &format!("{width}pt"));
            // A hair less, or rounding would add an empty page after each one.
            style(&sheet, "height", &format!("{}pt", height - 0.5));
        }
        let _ = sheet.append_child(content);
        let _ = sheets.append_child(&sheet);
    }
    let _ = body.append_child(&sheets);

    // Files that are printed instead of paper get the name of the page.
    let window_title = page.title();
    page.set_title(title);
    let title = title.to_owned();
    spawn_local(async move {
        let is_done = browser::print_by_window(PrintOrder { paper, title: &title }).await;
        if !is_done {
            let _ = window().print();
        }
        if document().title() == title {
            document().set_title(&window_title);
        }
        if !is_done {
            browser::pause(TIME_TO_DRAW).await;
        }
        sheets.remove();
    });
}
