//! The installed fonts, to choose one of them.

use super::{Glyph, Icon};
use crate::state::{App, use_app};
use leptos::{ev, prelude::*};
use model::font::InstalledFont;

/// Height of a row of the list, and how much of the list shows, in pixels.
const ROW: f64 = 22.0;
const LIST: f64 = 260.0;

#[derive(Clone, PartialEq)]
enum Row {
    Heading(&'static str),
    Font(InstalledFont),
}

fn rows(app: App, wanted: &str) -> Vec<Row> {
    let all = app.fonts.all();
    let wanted = wanted.trim().to_lowercase();
    let mut rows = Vec::new();
    if wanted.is_empty() {
        let recent = app.settings.with(|settings| settings.text_box.recent_fonts.clone());
        let known = recent.iter().filter_map(|name| all.iter().find(|font| font.name == *name));
        rows.extend(known.cloned().map(Row::Font));
        if !rows.is_empty() {
            rows.insert(0, Row::Heading("Recently Used"));
        }
    }
    rows.push(Row::Heading("All Installed Fonts"));
    let is_wanted = |font: &InstalledFont| {
        font.title().to_lowercase().contains(&wanted) || font.name.to_lowercase().contains(&wanted)
    };
    rows.extend(all.into_iter().filter(is_wanted).map(Row::Font));
    rows
}

/// Only builds the rows that show: every name is written in its own font, which has to be fetched.
#[component]
pub fn FontList(
    /// The PostScript name of the one in use.
    #[prop(into)]
    font: Signal<Option<String>>,
    #[prop(into)] choose: Callback<InstalledFont>,
) -> impl IntoView {
    let app = use_app();
    let wanted = RwSignal::new(String::new());
    let scroll = RwSignal::new(0.0);
    let rows = Memo::new(move |_| rows(app, &wanted.get()));
    let visible = Memo::new(move |_| {
        let first = (scroll.get() / ROW).floor() as usize;
        let count = (LIST / ROW).ceil() as usize + 1;
        rows.with(|rows| rows.iter().cloned().enumerate().skip(first).take(count).collect::<Vec<_>>())
    });
    let choose = move |font: InstalledFont| {
        app.change_settings(|settings| settings.text_box.used_font(&font.name));
        choose.run(font);
    };
    let row = move |(index, row): (usize, Row)| {
        let place = format!("top: {}px", index as f64 * ROW);
        match row {
            Row::Heading(title) => view! { <h4 style=place>{title}</h4> }.into_any(),
            Row::Font(shown) => {
                let title = shown.title();
                let name = StoredValue::new(shown.name.clone());
                let shown = StoredValue::new(shown);
                let is_current = move || font.with(|font| font.as_ref() == Some(&name.get_value()));
                view! {
                    <button
                        type="button"
                        style=place
                        class:active=is_current
                        aria-pressed=move || is_current().to_string()
                        on:click=move |_| choose(shown.get_value())
                    >
                        <i>{move || is_current().then(|| view! { <Icon glyph=Glyph::Check small=true /> })}</i>
                        <span style=move || app.fonts.css(&name.get_value())>{title.clone()}</span>
                    </button>
                }
                .into_any()
            }
        }
    };
    let on_scroll = move |event: ev::Event| {
        scroll.set(f64::from(event_target::<web_sys::HtmlElement>(&event).scroll_top()));
    };
    view! {
        <input
            type="search"
            autofocus
            spellcheck="false"
            placeholder="Search fonts…"
            aria-label="Search installed fonts"
            prop:value=wanted
            on:input=move |event| wanted.set(event_target_value(&event))
        />
        <div class="font-list" on:scroll=on_scroll>
            <div style:height=move || format!("{}px", rows.with(Vec::len) as f64 * ROW)>
                <For each=move || visible.get() key=|(index, row)| (*index, match row {
                    Row::Heading(title) => (*title).to_owned(),
                    Row::Font(font) => font.name.clone(),
                }) children=row />
            </div>
        </div>
    }
}
