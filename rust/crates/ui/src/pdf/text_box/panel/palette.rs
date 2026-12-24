//! The colours that are offered for words and fills.

use super::{Format, color_panel::ColorPanel};
use crate::{
    browser::{below, pointer},
    state::{App, use_app},
    widgets::{Glyph, Icon, Menu, MenuItem, PopupAt},
};
use leptos::prelude::*;
use model::pdf::{Rgba, TextBoxSettings};

/// What a colour is chosen for.
#[derive(Clone, Copy, PartialEq)]
enum Purpose {
    /// Only for the boxes.
    Use,
    /// For the palette too, as a new one.
    Add,
    /// Instead of one in the palette.
    Replace(usize),
}

fn colors(settings: &mut TextBoxSettings, is_fill: bool) -> &mut Vec<Rgba> {
    if is_fill { &mut settings.fill_colors } else { &mut settings.text_colors }
}

/// Two colours look the same if they are as close as this.
const CLOSE: f64 = 0.005;

fn apply(app: App, format: Format, is_fill: bool, color: Rgba) {
    if is_fill { format.set_fill(app, Some(color)) } else { format.set_text_color(app, color) }
}

#[component]
pub fn Palette(format: Format, is_fill: bool) -> impl IntoView {
    let app = use_app();
    let name = if is_fill { "Fill" } else { "Text" };
    let palette = Memo::new(move |_| {
        app.settings.with(|settings| {
            if is_fill { settings.text_box.fill_colors.clone() } else { settings.text_box.text_colors.clone() }
        })
    });
    let current =
        move || if is_fill { format.common(|style| style.fill) } else { format.common(|style| Some(style.color)) };
    let is_full = move || !palette.with(|palette| TextBoxSettings::has_room(palette));

    let panel = PopupAt::new(None);
    let purpose = RwSignal::new(Purpose::Use);
    let first = RwSignal::new(Rgba::BLACK);
    let ask = move |at, why, start| {
        purpose.set(why);
        first.set(start);
        panel.set(at);
    };
    let shown = move || {
        let style = untrack(|| format.shown());
        if is_fill { style.fill.unwrap_or(Rgba::WHITE) } else { style.color }
    };
    let choose = move |color: Rgba| {
        app.change_settings(|settings| {
            let palette = colors(&mut settings.text_box, is_fill);
            match purpose.get_untracked() {
                Purpose::Use => {}
                Purpose::Add => {
                    TextBoxSettings::add_color(palette, color);
                    // Whoever goes on choosing means the same new colour.
                    let at = palette.iter().position(|known| known.is_like(color, CLOSE));
                    purpose.set(at.map_or(Purpose::Use, Purpose::Replace));
                }
                Purpose::Replace(at) => {
                    if let Some(known) = palette.get_mut(at) {
                        *known = color;
                    }
                }
            }
        });
        apply(app, format, is_fill, color);
    };

    let menu = PopupAt::new(None);
    let clicked = RwSignal::new(0);
    let swatch = move |(index, color): (usize, Rgba)| {
        let is_active = move || current().flatten().is_some_and(|current| current.is_like(color, CLOSE));
        let mark = if color.contrast(Rgba::BLACK) > color.contrast(Rgba::WHITE) { "black" } else { "white" };
        let open_menu = move |event: web_sys::MouseEvent| {
            event.prevent_default();
            clicked.set(index);
            menu.set(Some(pointer(&event)));
        };
        view! {
            <button
                type="button"
                class="swatch"
                class:active=is_active
                aria-pressed=move || is_active().to_string()
                aria-label=format!("{name} Color {}: {}", index + 1, color.hex())
                style=format!("--swatch: {}; --mark: {mark}", color.css())
                on:click=move |_| apply(app, format, is_fill, color)
                on:contextmenu=open_menu
            >
                {move || is_active().then(|| view! { <Icon glyph=Glyph::Check small=true /> })}
            </button>
        }
    };
    let is_none = move || current() == Some(None);
    view! {
        <div class="palette-head">
            <span>{if is_fill { "Fill" } else { "Text Color" }}</span>
            <button
                type="button"
                class="plain"
                aria-label=format!("Add {name} Color")
                title=move || if is_full() { "Maximum 12 colors".to_owned() } else { format!("Add {} color", name.to_lowercase()) }
                disabled=is_full
                on:click=move |event| ask(below(&event), Purpose::Add, shown())
            >
                <Icon glyph=Glyph::Plus small=true />
            </button>
            <button
                type="button"
                class="plain"
                title=format!("Restore factory {} colors", name.to_lowercase())
                on:click=move |_| app.change_settings(|settings| {
                    let factory = std::mem::take(colors(&mut TextBoxSettings::default(), is_fill));
                    *colors(&mut settings.text_box, is_fill) = factory;
                })
            >
                "Reset"
            </button>
        </div>
        <div class="swatches">
            {is_fill.then(|| view! {
                <button
                    type="button"
                    class="swatch none"
                    class:active=is_none
                    aria-pressed=move || is_none().to_string()
                    aria-label="No Fill"
                    title="Transparent fill (None)"
                    on:click=move |_| format.set_fill(app, None)
                ></button>
            })}
            {move || palette.get().into_iter().enumerate().map(swatch).collect_view()}
        </div>
        <button
            type="button"
            class="plain"
            on:click=move |event| ask(below(&event), Purpose::Use, shown())
        >
            "More Colors…"
        </button>
        <ColorPanel at=panel first choose />
        <Menu at=menu>
            <MenuItem
                label="Edit Color…"
                press=move |()| {
                    let at = clicked.get_untracked();
                    let start = palette.with_untracked(|palette| palette.get(at).copied()).unwrap_or(Rgba::BLACK);
                    ask(menu.get_untracked(), Purpose::Replace(at), start);
                }
            />
            <MenuItem
                label="Remove Color"
                danger=true
                disabled=Signal::derive(move || palette.with(Vec::len) < 2)
                press=move |()| app.change_settings(|settings| {
                    colors(&mut settings.text_box, is_fill).remove(clicked.get_untracked());
                })
            />
        </Menu>
    }
}
