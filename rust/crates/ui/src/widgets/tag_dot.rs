use leptos::prelude::*;
use model::document::StatusTag;

/// The status of a document as a coloured dot.
#[component]
pub fn TagDot(tag: StatusTag) -> impl IntoView {
    let class = match tag {
        StatusTag::Todo => "tag-dot todo",
        StatusTag::Doing => "tag-dot doing",
        StatusTag::Done => "tag-dot done",
    };
    view! { <span class=class role="img" title=format!("Tag: {}", tag.label()) aria-label=tag.label()></span> }
}

/// The status of a document in words.
#[component]
pub fn TagCapsule(tag: StatusTag) -> impl IntoView {
    let color = match tag {
        StatusTag::Todo => "var(--todo)",
        StatusTag::Doing => "var(--doing)",
        StatusTag::Done => "var(--done)",
    };
    view! { <span class="tag-capsule" style:--tag=color>{tag.label()}</span> }
}
