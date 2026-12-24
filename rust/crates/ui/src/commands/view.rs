//! Commands on menus and buttons.

use super::Command;
use crate::{
    state::use_app,
    widgets::{Glyph, IconButton, MenuItem},
};
use leptos::prelude::*;

/// A menu entry with the command's name, shortcut and check mark.
#[component]
pub fn CommandItem(command: Command, #[prop(into, optional)] title: String) -> impl IntoView {
    let app = use_app();
    let title = if title.is_empty() { untrack(|| command.title_now(app)).to_owned() } else { title };
    let hint = untrack(|| command.shown_keys(app)).map(|keys| keys.label()).unwrap_or_default();
    view! {
        <MenuItem
            label=title
            hint
            checked=Signal::derive(move || command.is_on(app))
            disabled=Signal::derive(move || !command.is_available(app))
            // The menu is still closing. The command may open something itself.
            press=move |()| request_animation_frame(move || command.run(app))
        />
    }
}

/// A button with only an icon. The tooltip tells the shortcut.
#[component]
pub fn CommandButton(
    command: Command,
    #[prop(into)] glyph: Signal<Glyph>,
    #[prop(into)] title: Signal<String>,
) -> impl IntoView {
    let app = use_app();
    view! {
        <IconButton
            glyph
            label=Signal::derive(move || command.hint(app, &title.get()))
            disabled=Signal::derive(move || !command.is_available(app))
            press=move |_| command.run(app)
        />
    }
}

/// "Open in PiP" in the menus of tabs and files.
#[component]
pub fn FloatItem(path: String) -> impl IntoView {
    let app = use_app();
    let (is_afloat, can_float) = untrack(|| (app.is_afloat(&path), app.can_float(&path)));
    view! {
        <MenuItem
            label=if is_afloat { "Close PiP" } else { "Open in PiP" }
            glyph=if is_afloat { Glyph::FloatBack } else { Glyph::Float }
            disabled=!is_afloat && !can_float
            press=move |()| app.toggle_floating(&path)
        />
    }
}
