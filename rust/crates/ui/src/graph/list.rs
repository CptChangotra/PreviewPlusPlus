//! The same documents as a list, for those who cannot see or use the picture.

use super::{scene::Scene, view::glyph_of};
use crate::widgets::Icon;
use leptos::prelude::*;

#[component]
pub fn DocumentList(scene: Scene) -> impl IntoView {
    let nodes = move || {
        scene.revision.track();
        scene.stage.with_value(|stage| stage.snapshot.nodes.clone())
    };
    view! {
        <ul class="graph-list" aria-label="Documents in the graph">
            {move || nodes().into_iter().enumerate().map(|(index, node)| {
                let (glyph, links) = (glyph_of(&node), format!("{} links", node.links));
                let (label, path) = (node.label.clone(), node.path.clone());
                let open = move |event: web_sys::MouseEvent| {
                    scene.change(|stage| stage.select(Some(index)));
                    scene.selected.set(Some(index));
                    scene.open(&node, event.ctrl_key() || event.meta_key());
                };
                view! {
                    <li>
                        <button type="button" class:active=move || scene.selected.get() == Some(index) on:click=open>
                            <Icon glyph />
                            <span>
                                <strong>{label}</strong>
                                <small>{path}</small>
                            </span>
                            <small class="number">{links}</small>
                        </button>
                    </li>
                }
            }).collect_view()}
        </ul>
    }
}
