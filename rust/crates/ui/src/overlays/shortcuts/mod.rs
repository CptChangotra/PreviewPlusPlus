//! All shortcuts, to look through (Swift: ShortcutGuideView.swift).

mod catalog;

use super::palette::{PaletteEmpty, PaletteFrame, Scope, show_nearest};
use crate::{
    state::use_app,
    widgets::{Glyph, Icon, Keycaps},
};
use catalog::{Entry, entries, sections};
use leptos::{html, prelude::*};

#[component]
pub fn Shortcuts() -> impl IntoView {
    let app = use_app();
    let query = RwSignal::new(String::new());
    let selected = RwSignal::new(None::<usize>);
    let list = NodeRef::<html::Ul>::new();
    let all = untrack(|| entries(app));
    let found = Memo::new(move |_| query.with(|query| sections(&all, query)));
    let count = Memo::new(move |_| found.with(|found| found.iter().map(|(_, entries)| entries.len()).sum::<usize>()));
    Effect::new(move || {
        query.track();
        selected.set(None);
    });
    // Without a selection, the first press takes the first or the last row.
    let step = move |by: isize| {
        let Some(last) = count.get_untracked().checked_sub(1) else { return };
        let next = match selected.get_untracked() {
            Some(index) => index.saturating_add_signed(by).min(last),
            None if by > 0 => 0,
            None => last,
        };
        selected.set(Some(next));
        // Headings are rows of the list as well.
        let headings = found.with_untracked(|found| {
            let mut before = 0;
            found.iter().take_while(|(_, entries)| (before <= next).then(|| before += entries.len()).is_some()).count()
        });
        show_nearest(list, next + headings);
    };
    let row = move |index: usize, entry: Entry| {
        let keys = entry.keys.into_iter().enumerate().map(|(index, keys)| {
            view! {
                {(index > 0).then_some("/")}
                <Keycaps keys />
            }
        });
        view! {
            <li class="choice shortcut" class:selected=move || selected.get() == Some(index)>
                <Icon glyph=glyph(entry.section) />
                <span class="choice-text"><strong>{entry.title}</strong></span>
                <span class="choice-hint">{keys.collect_view()}</span>
            </li>
        }
    };
    let rows = move || {
        let mut index = 0;
        let section = |(title, entries): (&'static str, Vec<Entry>)| {
            let rows = entries.into_iter().map(|entry| {
                index += 1;
                row(index - 1, entry)
            });
            view! {
                <li class="palette-heading">{title}</li>
                {rows.collect_view()}
            }
        };
        found.get().into_iter().map(section).collect_view()
    };
    view! {
        <PaletteFrame
            scope=Signal::stored(Scope { glyph: Glyph::Keyboard, name: "Shortcuts".into(), ..Default::default() })
            placeholder="Search keyboard shortcuts".to_owned()
            query
            step
            submit=|_| {}
            footer=|| view! { <span class="palette-hint"><Keycaps keys=vec!["↑↓".to_owned()] />"Browse"</span> }
        >
            <Show
                when=move || { count.get() > 0 }
                fallback=|| view! { <PaletteEmpty text="No matching shortcuts." /> }
            >
                <ul class="palette-list" node_ref=list>{rows}</ul>
            </Show>
        </PaletteFrame>
    }
}

fn glyph(section: &str) -> Glyph {
    match section {
        "File" => Glyph::Document,
        "Edit" | "Find Options" => Glyph::Search,
        "View" | "PDF Reading" | "EPUB Reading" => Glyph::Rectangle,
        "PDF Tools" => Glyph::PenTip,
        "Markdown" => Glyph::List,
        "Panes" | "Sidebar" => Glyph::Sidebar,
        "Tabs and Navigation" | "Window" => Glyph::Stack,
        "Quick Open" => Glyph::Folder,
        "Graph" => Glyph::Graph,
        "Vim" => Glyph::TextCursor,
        _ => Glyph::Keyboard,
    }
}
