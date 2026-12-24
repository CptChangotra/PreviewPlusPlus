//! What a right click on an embedded PDF offers.

use super::{EmbedAction, state::Embedded};
use crate::{
    browser::copy_text,
    widgets::{Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::prelude::*;

#[component]
pub fn EmbedMenu(
    at: PopupAt,
    embedded: Embedded,
    source: StoredValue<String>,
    act: Callback<EmbedAction>,
) -> impl IntoView {
    let has_selection = move || embedded.selection.get().is_some();
    view! {
        <Menu at>
            <Show when=has_selection>
                <MenuItem label="Copy" press=move |()| embedded.copy() />
                <MenuLine />
            </Show>
            <MenuItem label="Open PDF in Tab" press=move |()| act.run(EmbedAction::Open) />
            <MenuItem label="Copy PDF Link" press=move |()| source.with_value(|source| copy_text(source)) />
            <MenuItem label="Edit Embed Syntax" press=move |()| act.run(EmbedAction::EditSource) />
            <MenuItem
                label="Highlight Selection"
                disabled=Signal::derive(move || !has_selection())
                press=move |()| embedded.highlight_selection()
            />
            <MenuItem
                label="Write Highlights to Source PDF"
                disabled=Signal::derive(move || embedded.highlights.with(Vec::is_empty))
                press=move |()| embedded.write_highlights()
            />
        </Menu>
    }
}
