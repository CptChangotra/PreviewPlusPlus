//! "Show Fonts" and "Text Color". Both stay open beside the text, and change whatever is selected.
//!
//! Swift: NSFontManager.orderFrontFontPanel and NSApp.orderFrontColorPanel

use crate::{
    browser::{closest, on_window_key},
    notes::{document::NoteDocument, editor::Editor},
    widgets::{FontList, Glyph, Icon, IconButton},
};
use leptos::{ev, prelude::*};
use model::{font::InstalledFont, pdf::Rgba};
use rtf::{Color, Style};
use std::sync::Arc;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Panel {
    Fonts,
    Color,
}

/// In the lower left corner of a file that can only be read: the reason why.
#[component]
pub fn LockPill(document: NoteDocument) -> impl IntoView {
    let lock = document.rich.lock;
    move || {
        lock.get().map(|lock| {
            view! {
                <span class="pill status-pill start lock-pill" title=lock.reason()>
                    <Icon glyph=Glyph::Lock small=true />
                    <span>{lock.reason()}</span>
                </span>
            }
        })
    }
}

/// The sizes that the font panel of a Mac offers.
const SIZES: [u16; 14] = [9, 10, 11, 12, 13, 14, 18, 24, 36, 48, 64, 72, 96, 144];

const COLORS: [Color; 12] = [
    Color(0, 0, 0),
    Color(110, 110, 115),
    Color(255, 59, 48),
    Color(255, 149, 0),
    Color(255, 204, 0),
    Color(52, 199, 89),
    Color(0, 199, 190),
    Color(0, 122, 255),
    Color(88, 86, 214),
    Color(175, 82, 222),
    Color(255, 45, 85),
    Color(162, 132, 94),
];

#[component]
pub fn RichPanel(editor: Editor) -> impl IntoView {
    let panel = editor.document.rich.panel;
    let is_writable = move || editor.document.is_writable();
    view! {
        {move || panel.get().filter(|_| is_writable()).map(|kind| view! { <Shown editor kind /> })}
    }
}

#[component]
fn Shown(editor: Editor, kind: Panel) -> impl IntoView {
    let close = move || editor.document.rich.panel.set(None);
    on_window_key(move |event| {
        if event.key() == "Escape" && !event.default_prevented() {
            event.prevent_default();
            close();
        }
    });
    // Whoever is writing can go on after a click in here.
    let keep_focus = |event: ev::MouseEvent| {
        if closest(event.target(), "input").is_none() {
            event.prevent_default();
        }
    };
    let look = Memo::new(move |_| {
        // The look belongs to the place of the cursor.
        editor.document.cursor.track();
        editor.document.rich.runs.track();
        untrack(|| editor.look_here())
    });
    let title = if kind == Panel::Fonts { "Fonts" } else { "Colors" };
    view! {
        <aside class="box-panel rich-panel" aria-label=title on:mousedown=keep_focus>
            <header>
                <h2>{title}</h2>
                <IconButton glyph=Glyph::Close label="Close" press=move |_| close() />
            </header>
            <div class="box-format">
                {match kind {
                    Panel::Fonts => view! { <Fonts editor look /> }.into_any(),
                    Panel::Color => view! { <Colors editor look /> }.into_any(),
                }}
            </div>
        </aside>
    }
}

#[component]
fn Fonts(editor: Editor, look: Memo<Arc<Style>>) -> impl IntoView {
    let fonts = editor.document.app.fonts;
    let font =
        Memo::new(move |_| look.with(|look| fonts.face(&look.font, look.bold, look.italic)).map(|font| font.name));
    let choose = move |font: InstalledFont| {
        let style = font.style.to_lowercase();
        let (bold, italic) = (style.contains("bold"), style.contains("italic") || style.contains("oblique"));
        editor.change_look(move |look| {
            look.font = font.family.as_str().into();
            (look.bold, look.italic) = (bold, italic);
        });
    };
    let size = move || look.with(|look| f64::from(look.size) / 2.0);
    let set_size = move |size: f64| {
        if (1.0..=1638.0).contains(&size) {
            editor.change_look(move |look| look.size = (size * 2.0).round() as u16);
        }
    };
    let typed = move |event: ev::Event| {
        if let Ok(size) = event_target_value(&event).trim().replace(',', ".").parse() {
            set_size(size);
        }
    };
    let offered = move |points: u16| {
        let is_active = move || size() == f64::from(points);
        view! {
            <button type="button" class="format-button" class:active=is_active on:click=move |_| set_size(points.into())>
                {points}
            </button>
        }
    };
    view! {
        <FontList font choose />
        <hr />
        <div class="format-row">
            <span>"Size"</span>
            <input
                type="text"
                inputmode="decimal"
                class="format-size"
                aria-label="Font Size"
                prop:value=move || size().to_string()
                on:change=typed
                on:keydown=move |event| if event.key() == "Enter" { typed(event.into()); }
            />
        </div>
        <div class="rich-sizes">{SIZES.map(offered).collect_view()}</div>
    }
}

#[component]
fn Colors(editor: Editor, look: Memo<Arc<Style>>) -> impl IntoView {
    let color = move || look.with(|look| look.color);
    let swatch = move |shown: Color| {
        let Color(red, green, blue) = shown;
        // Black is what text has that says nothing about its colour.
        let meant = (shown != Color(0, 0, 0)).then_some(shown);
        view! {
            <button
                type="button"
                class="swatch"
                class:active=move || color() == meant
                aria-label=format!("Red {red}, green {green}, blue {blue}")
                style:background=format!("rgb({red} {green} {blue})")
                on:click=move |_| editor.set_rich_color(meant)
            ></button>
        }
    };
    let hex = move || {
        let Color(red, green, blue) = color().unwrap_or(Color(0, 0, 0));
        format!("#{red:02x}{green:02x}{blue:02x}")
    };
    let choose = move |event: ev::Event| {
        if let Some(Rgba { r, g, b, .. }) = Rgba::from_hex(&event_target_value(&event)) {
            let part = |part: f64| (part * 255.0).round() as u8;
            editor.set_rich_color(Some(Color(part(r), part(g), part(b))));
        }
    };
    view! {
        <div class="swatches">{COLORS.map(swatch).collect_view()}</div>
        <label class="format-row">
            <span>"Other Color"</span>
            <input type="color" prop:value=hex on:change=choose />
        </label>
    }
}
