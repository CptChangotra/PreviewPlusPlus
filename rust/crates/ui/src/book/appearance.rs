//! The panel behind "Aa" (Swift: EPUBAppearancePanelView.swift).

use super::BookDocument;
use crate::{
    state::use_app,
    widgets::{Popup, PopupAt},
};
use leptos::prelude::*;
use model::book::{BookFont, BookLook, LineSpacing, Margins, Theme};

/// The slider is close enough to a preset to light its button.
const NEAR: f64 = 0.08;

#[component]
pub fn Appearance(document: BookDocument, at: PopupAt) -> impl IntoView {
    // A theme that is only tried on goes with the panel.
    Effect::new(move || {
        if at.with(Option::is_none) {
            document.tried_theme.set(None);
        }
    });
    view! {
        <Popup at above=true class="book-looks">
            <Panel document />
        </Popup>
    }
}

#[component]
fn Panel(document: BookDocument) -> impl IntoView {
    let look = Memo::new(move |_| document.look());
    let is_fixed = document.book.with_untracked(|book| book.as_ref().is_some_and(|book| book.is_fixed));
    let reset = move |_| {
        document.tried_theme.set(None);
        document.change_look(|look| *look = BookLook::default());
    };
    view! {
        <header>
            <h2>"Appearance"</h2>
            <button type="button" class="small" on:click=reset>"Reset to defaults"</button>
        </header>
        <h3>"Theme"</h3>
        <div class="book-themes">{Theme::ALL.map(|theme| view! { <Swatch document theme /> }).collect_view()}</div>
        <hr />
        <fieldset disabled=is_fixed>
            <h3>"Font"</h3>
            <Fonts document look />
            <FontSize document look />
            <Spacing document look />
            <h3>"Margins"</h3>
            <div class="segmented" role="group" aria-label="Margins">
                {Margins::ALL.map(|margins| view! {
                    <button
                        type="button"
                        class:active=move || look.with(|look| look.margins == margins)
                        on:click=move |_| document.change_look(|look| look.margins = margins)
                    >
                        {margins.label()}
                    </button>
                }).collect_view()}
            </div>
            <hr />
            <Toggle
                label="Justification"
                get=Signal::derive(move || look.with(|look| look.is_justified))
                set=move |is_on| document.change_look(|look| look.is_justified = is_on)
            />
            <Toggle
                label="Hyphenation"
                get=Signal::derive(move || look.with(|look| look.hyphenates))
                set=move |is_on| document.change_look(|look| look.hyphenates = is_on)
            />
            <Toggle
                label="Use book styles"
                get=Signal::derive(move || look.with(|look| look.uses_own_styles))
                set=move |is_on| document.change_look(|look| look.uses_own_styles = is_on)
            />
        </fieldset>
        {is_fixed.then(|| view! {
            <p class="form-caption">"Fixed-layout book: only background theme is adjustable."</p>
        })}
    }
}

/// "Aa" on the colours of a theme. The book tries it on while the pointer is there.
#[component]
fn Swatch(document: BookDocument, theme: Theme) -> impl IntoView {
    let app = use_app();
    let is_chosen = move || document.look().theme == theme;
    let colors = move || {
        let palette = theme.palette(app.is_dark.get());
        match theme {
            Theme::Auto => "background: linear-gradient(90deg, #ffffff 50%, #1e1e1e 50%); color: #808080".to_owned(),
            _ => format!("background: {}; color: {}", palette.swatch, palette.text),
        }
    };
    let leave = move |_| {
        document.tried_theme.update(|tried| {
            tried.take_if(|tried| *tried == theme);
        });
    };
    view! {
        <button
            type="button"
            class="book-theme"
            class:active=is_chosen
            aria-label=format!("{} theme", theme.label())
            aria-pressed=move || is_chosen().to_string()
            on:pointerenter=move |_| document.tried_theme.set(Some(theme))
            on:pointerleave=leave
            on:click=move |_| {
                document.tried_theme.set(None);
                document.change_look(|look| look.choose_theme(theme));
            }
        >
            <span class="book-swatch" class:bold=theme == Theme::Bold style=colors>"Aa"</span>
            {theme.label()}
        </button>
    }
}

#[component]
fn Fonts(document: BookDocument, look: Memo<BookLook>) -> impl IntoView {
    let choose = move |event| {
        let index = event_target_value(&event).parse::<usize>().ok();
        if let Some(font) = index.and_then(|index| BookFont::ALL.get(index)) {
            document.change_look(|look| look.font = *font);
        }
    };
    let option = |(index, font): (usize, BookFont)| {
        view! {
            <option value=index.to_string() selected=move || look.with(|look| look.font == font)>{font.label()}</option>
        }
    };
    view! {
        <select aria-label="Font" on:change=choose>{BookFont::ALL.into_iter().enumerate().map(option).collect_view()}</select>
    }
}

#[component]
fn FontSize(document: BookDocument, look: Memo<BookLook>) -> impl IntoView {
    let (least, most) = BookLook::FONT_SIZES;
    let size = move || look.with(|look| look.font_size);
    let set = move |size: f64| document.change_look(|look| look.font_size = size.clamp(least, most));
    view! {
        <h3>"Font Size" <output>{move || format!("{:.0} pt", size())}</output></h3>
        <div class="book-size">
            <button type="button" class="small" aria-label="Decrease Font Size" on:click=move |_| set(untrack(size) - 1.0)>"A"</button>
            <input
                type="range"
                aria-label="Font Size"
                min=least
                max=most
                step="1"
                prop:value=move || size().to_string()
                on:input=move |event| if let Ok(size) = event_target_value(&event).parse() { set(size) }
            />
            <button type="button" class="large" aria-label="Increase Font Size" on:click=move |_| set(untrack(size) + 1.0)>"A"</button>
        </div>
    }
}

#[component]
fn Spacing(document: BookDocument, look: Memo<BookLook>) -> impl IntoView {
    let (least, most) = BookLook::LINE_SPACINGS;
    let spacing = move || look.with(|look| look.line_spacing);
    let set = move |spacing: f64| document.change_look(|look| look.line_spacing = spacing.clamp(least, most));
    let preset = |preset: LineSpacing| {
        view! {
            <button
                type="button"
                class="small"
                class:active=move || (spacing() - preset.value()).abs() < NEAR
                on:click=move |_| set(preset.value())
            >
                {preset.label()}
            </button>
        }
    };
    view! {
        <h3>"Line Spacing" <output>{move || format!("{:.2}x", spacing())}</output></h3>
        <div class="book-spacings">{LineSpacing::ALL.map(preset).collect_view()}</div>
        <input
            type="range"
            aria-label="Line Spacing"
            min=least
            max=most
            step="0.05"
            prop:value=move || spacing().to_string()
            on:input=move |event| if let Ok(spacing) = event_target_value(&event).parse() { set(spacing) }
        />
    }
}

#[component]
fn Toggle(label: &'static str, get: Signal<bool>, #[prop(into)] set: Callback<bool>) -> impl IntoView {
    view! {
        <label class="book-toggle">
            <input type="checkbox" prop:checked=get on:change=move |event| set.run(event_target_checked(&event)) />
            {label}
        </label>
    }
}
