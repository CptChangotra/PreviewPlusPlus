use super::{controls::ControlBar, list::DocumentList, mouse::Mouse, scene::Scene};
use crate::{
    browser::{is_editable, on_window_key, use_size},
    state::{App, use_app},
    widgets::{Glyph, Icon},
};
use graph::Node;
use leptos::{ev, html, prelude::*};
use model::document::DocumentKind;

#[component]
pub fn GraphView() -> impl IntoView {
    let app = use_app();
    let Some(project) = app.project() else { return ().into_any() };
    let container = NodeRef::<html::Div>::new();
    let canvas = NodeRef::<html::Canvas>::new();
    let scene = Scene::new(project, canvas, use_size(container));
    Effect::new(move || {
        app.changed.track();
        scene.load();
    });
    follow_filters(scene);
    follow_tabs(scene);
    Effect::new(move || {
        scene.size.track();
        app.is_dark.track();
        canvas.track();
        scene.draw();
    });
    on_window_key(move |event| {
        let is_mine = untrack(|| is_in_front(app)) && app.overlay.with_untracked(Option::is_none);
        if is_mine && !event.default_prevented() && !is_editable(event.target()) && press(scene, &event) {
            event.prevent_default();
        }
    });
    let mouse = Mouse::new(scene);
    let hovered = move || {
        scene.revision.track();
        let index = scene.hovered.get()?;
        scene.stage.with_value(|stage| stage.snapshot.nodes.get(index).cloned())
    };
    view! {
        <div class="graph" node_ref=container>
            <canvas
                class:over-node=move || scene.hovered.get().is_some()
                class:holding=mouse.is_holding
                class:hidden=scene.is_list
                aria-label="Graph of linked documents"
                node_ref=canvas
                on:pointerdown=move |event| mouse.press(&event)
                on:pointermove=move |event| mouse.moved(&event)
                on:pointerup=move |event| mouse.release(&event)
                on:pointercancel=move |event| mouse.release(&event)
                on:pointerleave=move |_| mouse.leave()
                on:dblclick=move |event| mouse.press_twice(&event)
                on:wheel=move |event| mouse.turn(&event)
            ></canvas>
            <Show when=move || scene.is_list.get()><DocumentList scene /></Show>
            <ControlBar scene />
            {move || hovered().map(|node| view! { <HoverPill node /> })}
        </div>
    }
    .into_any()
}

/// Which document is under the pointer.
#[component]
fn HoverPill(node: Node) -> impl IntoView {
    let links = if node.links == 1 { "· 1 link".to_owned() } else { format!("· {} links", node.links) };
    view! {
        <div class="graph-pill graph-hover">
            <Icon glyph=glyph_of(&node) />
            <strong>{node.path}</strong>
            <small>{links}</small>
        </div>
    }
}

pub fn glyph_of(node: &Node) -> Glyph {
    if node.is_missing { Glyph::Question } else { Glyph::for_kind(node.kind) }
}

fn is_in_front(app: App) -> bool {
    app.session.with(|session| session.focused().is_some_and(|pane| pane.kind == DocumentKind::Graph))
}

/// Other filters show other dots.
fn follow_filters(scene: Scene) {
    Effect::new(move |before: Option<()>| {
        scene.filters.track();
        if before.is_some() {
            scene.build(scene.filters.with_untracked(|filters| filters.is_local));
        }
    });
    Effect::new(move || {
        let query = scene.query.get();
        scene.change(|stage| stage.search(&query));
    });
}

/// The local graph is about the note in front. The whole one greets whoever comes back to it.
fn follow_tabs(scene: Scene) {
    let app = scene.app;
    let front = Memo::new(move |_| app.session.with(|session| session.focused().map(|pane| pane.id)));
    Effect::new(move |before: Option<()>| {
        // A memo is only worked out for whoever reads it.
        front.get();
        if before.is_none() {
            return;
        }
        if scene.filters.with_untracked(|filters| filters.is_local) {
            scene.build(true);
        } else if untrack(|| is_in_front(app)) {
            let now = super::scene::now();
            scene.change(|stage| stage.greet(now));
        } else {
            // The dot of the current note looks different.
            scene.draw();
        }
    });
}

/// Returns whether the key meant something here.
fn press(scene: Scene, event: &ev::KeyboardEvent) -> bool {
    if event.ctrl_key() || event.meta_key() || event.alt_key() {
        return false;
    }
    match event.key().as_str() {
        "ArrowLeft" | "ArrowUp" => scene.change(|stage| stage.step_selection(-1)),
        "ArrowRight" | "ArrowDown" => scene.change(|stage| stage.step_selection(1)),
        "Enter" => scene.open_selected(),
        "Escape" if scene.stage.with_value(|stage| stage.selected.is_some()) => {
            scene.change(|stage| stage.select(None));
        }
        _ => return false,
    }
    true
}
