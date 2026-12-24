//! Stands where a document would be when it cannot be shown (Swift: `ContentUnavailableView`).

use super::{Glyph, Icon};
use leptos::prelude::*;

/// Its children are the buttons.
#[component]
pub fn Unavailable(
    glyph: Glyph,
    #[prop(into)] title: String,
    #[prop(into)] text: String,
    children: Children,
) -> impl IntoView {
    view! {
        <div class="unavailable" role="alert">
            <Icon glyph=glyph />
            <h2>{title}</h2>
            <p>{text}</p>
            <div>{children()}</div>
        </div>
    }
}
