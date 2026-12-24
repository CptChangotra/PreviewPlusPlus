//! Words that are selected or were searched for.

use super::Area;
use crate::pdf::viewer::Viewer;
use leptos::prelude::*;

#[component]
pub fn MarkedWords(index: usize, viewer: Viewer) -> impl IntoView {
    let matches = move || {
        let current = viewer.find.current.get();
        viewer.matches.with(|matches| {
            let on_page = matches.iter().enumerate().filter(|(_, found)| found.page == index);
            let area = |(position, found): (usize, &model::pdf::PageMatch)| {
                let class = if position == current { "match current" } else { "match" };
                view! { <Area bounds=found.bounds class /> }
            };
            on_page.map(area).collect_view()
        })
    };
    let selected = move || {
        let page = viewer.selected_text().into_iter().find(|page| page.page == index)?;
        Some(page.lines.into_iter().map(|line| view! { <Area bounds=line class="selected-words" /> }).collect_view())
    };
    view! { {matches} {selected} }
}

/// The words of the page for screen readers.
#[component]
pub fn PageText(index: usize, viewer: Viewer) -> impl IntoView {
    let text = Memo::new(move |_| {
        viewer.document.texts.with(|texts| {
            let lines = texts.get(&index).map(Vec::as_slice).unwrap_or_default();
            lines.iter().map(|line| line.text()).collect::<Vec<_>>().join("\n")
        })
    });
    view! { <div class="for-screen-readers">{text}</div> }
}
