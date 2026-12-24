//! The table of contents of a PDF, book or note (Swift: TableOfSectionsSpaceView.swift).

use super::{SpaceEmpty, SpaceHeader};
use crate::{
    state::{App, Jump, OpenDocument, use_app},
    steering::{ListKey, show_row, use_list},
    widgets::{Glyph, Icon, IconButton},
};
use leptos::{html, prelude::*};
use std::collections::HashSet;

#[derive(Clone, Debug, PartialEq)]
struct Section {
    title: String,
    level: usize,
    /// "p.12"
    label: String,
    /// A page, chapter or line.
    target: usize,
}

#[component]
pub fn Sections() -> impl IntoView {
    let app = use_app();
    let sections = Memo::new(move |_| app.focused_document().map(sections_of).unwrap_or_default());
    // The numbers of the sections whose own sections are hidden.
    let closed = RwSignal::new(HashSet::<usize>::new());
    Effect::new(move || {
        sections.track();
        closed.set(HashSet::new());
    });
    let parents = Memo::new(move |_| {
        sections.with(|all| (0..all.len()).filter(|index| has_inner(all, *index)).collect::<HashSet<_>>())
    });
    let are_closed = Memo::new(move |_| parents.with(|parents| closed.with(|closed| parents.is_subset(closed))));
    let visible = Memo::new(move |_| sections.with(|all| closed.with(|closed| visible(all, closed))));
    let toggle = move |index: usize| {
        closed.update(|closed| {
            if !closed.remove(&index) {
                closed.insert(index);
            }
        });
    };
    // The section that Vim's keys are on.
    let cursor = RwSignal::new(None::<usize>);
    use_list(app.steering, move |key| {
        let rows = visible.get_untracked();
        let place = cursor.get_untracked().and_then(|index| rows.iter().position(|row| *row == index));
        if let Some(next) = key.step(place, rows.len()) {
            return cursor.set(Some(rows[next]));
        }
        let Some(index) = place.map(|place| rows[place]) else { return };
        let is_parent = parents.with_untracked(|parents| parents.contains(&index));
        let is_closed = closed.with_untracked(|closed| closed.contains(&index));
        match key {
            ListKey::Collapse if is_parent && !is_closed => toggle(index),
            ListKey::Collapse => {
                let outer = sections.with_untracked(|all| outer_of(all, index));
                cursor.set(Some(outer.unwrap_or(index)));
            }
            ListKey::Expand if is_closed => toggle(index),
            _ => {
                if let Some(target) = sections.with_untracked(|all| all.get(index).map(|section| section.target)) {
                    go(app, target);
                    app.enter_document(None);
                }
            }
        }
    });
    let row = move |index: usize| {
        let element = NodeRef::<html::Div>::new();
        Effect::new(move || {
            if cursor.get() == Some(index)
                && let Some(element) = element.get()
            {
                show_row(&element);
            }
        });
        let section = sections.with_untracked(|all| all.get(index).cloned())?;
        let is_parent = parents.with_untracked(|parents| parents.contains(&index));
        let arrow = Signal::derive(move || {
            if closed.with(|closed| closed.contains(&index)) { Glyph::ChevronRight } else { Glyph::ChevronDown }
        });
        let is_top = section.level == 0;
        Some(view! {
            <div
                class="section-row"
                class:top=is_top
                class:steered-to=move || cursor.get() == Some(index)
                node_ref=element
                style:--depth=section.level.to_string()
            >
                <span class="section-fold">
                    {is_parent.then(|| view! {
                        <button type="button" aria-label="Show or hide what is inside" on:click=move |_| toggle(index)><Icon glyph=arrow /></button>
                    })}
                </span>
                <span class="section-mark">
                    {if is_top { view! { <Icon glyph=Glyph::PinFilled /> }.into_any() } else { view! { <i></i> }.into_any() }}
                </span>
                <button type="button" class="section-title" title=section.title.clone() on:click=move |_| go(app, section.target)>
                    {section.title.clone()}
                </button>
                <span class="count">{section.label.clone()}</span>
            </div>
        })
    };
    view! {
        <SpaceHeader glyph=Glyph::Pin title="Table of Sections">
            <Show when=move || parents.with(|parents| !parents.is_empty())>
                <IconButton
                    glyph=Signal::derive(move || if are_closed.get() { Glyph::ExpandSquare } else { Glyph::CollapseSquare })
                    label=Signal::derive(move || {
                        if are_closed.get() { "Expand All Sections" } else { "Collapse All Sections" }.to_owned()
                    })
                    press=move |_| {
                        let next = if are_closed.get_untracked() { HashSet::new() } else { parents.get_untracked() };
                        closed.set(next);
                    }
                />
            </Show>
        </SpaceHeader>
        <div class="space-line"></div>
        <Show
            when=move || sections.with(|all| !all.is_empty())
            fallback=move || if app.focused_document().is_some() {
                view! {
                    <SpaceEmpty
                        glyph=Glyph::Pin
                        title="No Sections"
                        text="Headings, PDF outline items, or EPUB chapters appear here."
                    />
                }
            } else {
                view! {
                    <SpaceEmpty
                        glyph=Glyph::Pin
                        title="Nothing Open"
                        text="Open a PDF, Markdown note, or EPUB to browse its sections."
                    />
                }
            }
        >
            <div class="space-scroll sections">
                {move || {
                    sections.track();
                    visible.get().into_iter().map(row).collect_view()
                }}
            </div>
        </Show>
    }
}

fn go(app: App, target: usize) {
    match untrack(|| app.focused_document()) {
        Some(OpenDocument::Pdf(viewer)) => viewer.go_to(target),
        Some(OpenDocument::Book(book)) => book.go_to(target),
        Some(OpenDocument::Note(editor)) => {
            let slug = editor.document.rendered.with_untracked(|note| {
                note.headings.iter().find(|heading| heading.line == target).map(|heading| heading.slug.clone())
            });
            app.jump.set(slug.map(|slug| (editor.document.pane, Jump::Heading(slug))));
        }
        _ => {}
    }
}

fn sections_of(document: OpenDocument) -> Vec<Section> {
    match document {
        OpenDocument::Pdf(viewer) => viewer.document.info.with(|info| {
            let Some(info) = info else { return Vec::new() };
            let page = |page: usize, title: String, level| Section {
                title,
                level,
                label: format!("p.{}", page + 1),
                target: page,
            };
            if info.outline.is_empty() {
                return (0..info.pages.len()).map(|index| page(index, format!("Page {}", index + 1), 0)).collect();
            }
            info.outline.iter().map(|item| page(item.page, item.title.clone(), item.level)).collect()
        }),
        OpenDocument::Book(book) => book.book.with(|book| {
            let chapters = book.iter().flat_map(|book| &book.chapters).enumerate();
            let section = |(index, chapter): (usize, &model::book::Chapter)| Section {
                title: chapter.title.clone(),
                level: 0,
                label: String::new(),
                target: index,
            };
            chapters.map(section).collect()
        }),
        OpenDocument::Note(editor) => editor.document.rendered.with(|note| {
            let least = note.headings.iter().map(|heading| heading.level).min().unwrap_or(1);
            let headings = note.headings.iter();
            headings
                .map(|heading| Section {
                    title: heading.title.clone(),
                    level: heading.level - least,
                    label: String::new(),
                    target: heading.line,
                })
                .collect()
        }),
        OpenDocument::Picture(_) => Vec::new(),
    }
}

fn has_inner(sections: &[Section], index: usize) -> bool {
    sections.get(index + 1).is_some_and(|next| next.level > sections[index].level)
}

/// The section around one.
fn outer_of(sections: &[Section], index: usize) -> Option<usize> {
    sections[..index].iter().rposition(|section| section.level < sections[index].level)
}

/// The numbers of the sections that are not inside of a closed one.
fn visible(sections: &[Section], closed: &HashSet<usize>) -> Vec<usize> {
    let mut hidden_below = None;
    let is_visible = |index: &usize| {
        let level = sections[*index].level;
        if hidden_below.is_some_and(|limit| level > limit) {
            return false;
        }
        hidden_below = closed.contains(index).then_some(level);
        true
    };
    (0..sections.len()).filter(is_visible).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn closed_sections_hide_everything_inside() {
        let section = |level| Section { title: String::new(), level, label: String::new(), target: 0 };
        let all = [0, 1, 2, 1, 0, 1].map(section);
        let shown = |closed: &[usize]| visible(&all, &closed.iter().copied().collect());
        assert_eq!(shown(&[]), [0, 1, 2, 3, 4, 5]);
        assert_eq!(shown(&[0]), [0, 4, 5]);
        assert_eq!(shown(&[1, 4]), [0, 1, 3, 4]);
        assert!(has_inner(&all, 0) && !has_inner(&all, 2));
        assert_eq!([0, 2, 3, 5].map(|index| outer_of(&all, index)), [None, Some(1), Some(0), Some(4)]);
    }
}
