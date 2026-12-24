//! Marking passages and turning to other chapters.

use super::{
    pdf::Colors,
    section::{ToolRow, ToolSection},
};
use crate::{commands::Command, pdf::Tool, state::use_app};
use leptos::prelude::*;
use model::pdf::MarkupStyle;

#[component]
pub fn BookTools() -> impl IntoView {
    let app = use_app();
    view! {
        <ToolSection title="Annotate" aside=move || view! { <Colors choose=move |color| app.ink_color.set(color) /> }>
            {MarkupStyle::ALL.map(|style| view! { <ToolRow command=Command::Arm(Tool::Markup(style)) /> }).collect_view()}
            <ToolRow command=Command::Arm(Tool::Note) />
        </ToolSection>
        <ToolSection title="Chapters">
            <ToolRow command=Command::PreviousPage />
            <ToolRow command=Command::NextPage />
            <p class="tool-hint">"Use ↑ / ↓ to scroll and ← / → to switch chapters."</p>
        </ToolSection>
    }
}
