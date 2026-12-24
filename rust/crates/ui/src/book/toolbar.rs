//! The pills in the lower left corner: the chapters, the look and the size of the text.

use super::{BookDocument, appearance::Appearance, look::theme_name};
use crate::{
    browser,
    widgets::{Glyph, Icon, Menu, MenuItem, PopupAt},
};
use leptos::prelude::*;

/// One press of the buttons for the size.
const STEP: f64 = 0.1;

#[component]
pub fn Toolbar(document: BookDocument) -> impl IntoView {
    let looks = PopupAt::new(None);
    let has_chapters = move || document.chapter_count() > 0;
    view! {
        <div class="book-bar" data-theme=move || theme_name(&document.palette())>
            <Show when=has_chapters><Chapters document /></Show>
            <div class="pill">
                <Show when=move || !document.app.is_floating()>
                    <Button
                        glyph=Glyph::TextStyle
                        label="Themes & Reading Appearance"
                        press=move |event| looks.set(if looks.get_untracked().is_some() { None } else { browser::above(&event) })
                    />
                </Show>
                <Button glyph=Glyph::TextSmaller label="Smaller Text" press=move |_| document.zoom_by(Some(-STEP)) />
                <Button glyph=Glyph::TextLarger label="Larger Text" press=move |_| document.zoom_by(Some(STEP)) />
            </div>
        </div>
        <Appearance document at=looks />
    }
}

/// "‹ 3. The Garden ›"
#[component]
fn Chapters(document: BookDocument) -> impl IntoView {
    let menu = PopupAt::new(None);
    let number = document.chapter;
    let name = move || format!("{}. {}", number.get() + 1, document.chapter_title());
    let about = move || {
        document.book.with(|book| {
            let book = book.as_ref()?;
            Some(
                [Some(book.title.as_str()), book.author.as_deref()]
                    .into_iter()
                    .flatten()
                    .collect::<Vec<_>>()
                    .join(" · "),
            )
        })
    };
    let entries = move || {
        let titles = document.book.with(|book| {
            let chapters = book.iter().flat_map(|book| &book.chapters).enumerate();
            chapters.map(|(index, chapter)| format!("{}. {}", index + 1, chapter.title)).collect::<Vec<_>>()
        });
        let entry = |(index, label): (usize, String)| {
            view! {
                <MenuItem
                    label
                    checked=Signal::derive(move || number.get() == index)
                    press=move |()| document.go_to(index)
                />
            }
        };
        titles.into_iter().enumerate().map(entry).collect_view()
    };
    view! {
        <div class="pill">
            <Button
                glyph=Glyph::Back
                label="Previous Chapter (←)"
                disabled=Signal::derive(move || number.get() == 0)
                press=move |_| document.step(-1)
            />
            <button
                type="button"
                class="chapter"
                aria-label="Chapter"
                aria-haspopup="menu"
                title=about
                on:click=move |event| menu.set(browser::above(&event))
            >
                <span>{name}</span>
            </button>
            <Button
                glyph=Glyph::Forward
                label="Next Chapter (→)"
                disabled=Signal::derive(move || number.get() + 1 >= document.chapter_count())
                press=move |_| document.step(1)
            />
        </div>
        <Menu at=menu above=true><div class="long-menu">{entries}</div></Menu>
    }
}

#[component]
fn Button(
    glyph: Glyph,
    label: &'static str,
    #[prop(into, optional)] disabled: Signal<bool>,
    #[prop(into)] press: Callback<leptos::ev::MouseEvent>,
) -> impl IntoView {
    view! {
        <button type="button" class="icon-only book-button" title=label aria-label=label disabled=disabled on:click=move |event| press.run(event)>
            <Icon glyph />
        </button>
    }
}
