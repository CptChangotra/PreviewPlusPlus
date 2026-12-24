//! Shows where a dragged tab would open, and carries its name beside the pointer
//! (Swift: TabDropPreview in WorkspaceWindowComponents.swift).

use super::{
    drop::{Held, Zone, canvas},
    use_tab_drag,
};
use crate::widgets::Icon;
use leptos::prelude::*;

/// The name stays this far inside of the documents.
const SIDE: f64 = 90.0;
const BELOW: f64 = 30.0;
const BOTTOM: f64 = 24.0;

#[component]
pub fn DropPreview() -> impl IntoView {
    let drag = use_tab_drag();
    let zone = Memo::new(move |_| drag.held().and_then(|held| held.zone));
    let place = |Zone { left, top, width, height, .. }: Zone| {
        format!("left: {left}px; top: {top}px; width: {width}px; height: {height}px")
    };
    let chip = |Held { at: (x, y), label, glyph, .. }: Held| {
        let (x, y) = canvas().map_or((x, y), |area| {
            let (left, right) = (area.left() + SIDE, (area.right() - SIDE).max(area.left() + SIDE));
            (x.clamp(left, right), (y + BELOW).min(area.bottom() - BOTTOM))
        });
        view! {
            <div class="tab-chip" style:left=format!("{x}px") style:top=format!("{y}px") aria-hidden="true">
                <Icon glyph />
                {label}
            </div>
        }
    };
    view! {
        {move || zone.get().map(|zone| view! { <div class="tab-drop" style=place(zone) aria-hidden="true"></div> })}
        {move || drag.held().map(chip)}
    }
}
