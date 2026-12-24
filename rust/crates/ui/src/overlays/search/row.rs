use super::Panel;
use crate::widgets::{Glyph, Icon, Menu, MenuItem};
use leptos::{ev, prelude::*};
use model::{
    document::DocumentKind,
    search::{Place, SearchHit},
};
use std::ops::Range;

#[component]
pub fn Row(panel: Panel, index: usize) -> impl IntoView {
    let hit = panel.hit(index)?;
    let is_selected = move || panel.selected.get() == index;
    let open_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        panel.menu.set(index);
        panel.menu_at.set(Some((f64::from(event.client_x()), f64::from(event.client_y()))));
    };
    Some(view! {
        <li
            role="option"
            class="choice match-row"
            class:selected=is_selected
            aria-selected=move || is_selected().to_string()
            on:click=move |event: ev::MouseEvent| panel.open(index, event.ctrl_key() || event.meta_key())
            on:auxclick=move |event: ev::MouseEvent| if event.button() == 1 { panel.open(index, true) }
            on:contextmenu=open_menu
        >
            <Icon glyph=Glyph::for_kind(hit.kind) />
            <span class="choice-text">
                <span class="match-head">
                    <strong>{title(&hit)}</strong>
                    <span class="choice-hint">{place(&hit)}</span>
                </span>
                {(!hit.is_name).then(|| view! {
                    <span class="match-snippet">{highlighted(&hit.snippet, &hit.highlight)}</span>
                })}
            </span>
        </li>
    })
}

/// The path. If the name was found, the match stands out in it.
fn title(hit: &SearchHit) -> AnyView {
    match hit.path.strip_suffix(&hit.snippet).filter(|_| hit.is_name) {
        Some(folder) => view! { {folder.to_owned()} {highlighted(&hit.snippet, &hit.highlight)} }.into_any(),
        None => hit.path.clone().into_any(),
    }
}

fn place(hit: &SearchHit) -> String {
    match hit.place {
        _ if hit.is_name => "File name".to_owned(),
        Some(Place::Page(page)) => format!("Page {}", page + 1),
        Some(Place::Chapter(chapter)) => format!("Chapter {}", chapter + 1),
        Some(Place::Line(line)) => format!("Line {}", line + 1),
        None if hit.kind == DocumentKind::Image => "Image text".to_owned(),
        None => String::new(),
    }
}

fn highlighted(text: &str, range: &Range<usize>) -> impl IntoView + use<> {
    let part = |range: Range<usize>| text.get(range).unwrap_or_default().to_owned();
    view! {
        {part(0..range.start)}
        <mark>{part(range.clone())}</mark>
        {part(range.end..text.len())}
    }
}

#[component]
pub fn RowMenu(panel: Panel) -> impl IntoView {
    let index = move || panel.menu.get_untracked();
    view! {
        <Menu at=panel.menu_at>
            <MenuItem label="Open in New Tab" press=move |()| panel.open(index(), true) />
            {panel.hit(index()).filter(|hit| hit.can_copy).map(|_| view! {
                <MenuItem label="Copy with Source" press=move |()| panel.copy(index()) />
            })}
        </Menu>
    }
}
