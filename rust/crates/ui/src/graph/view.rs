use super::{
    drawing::{Camera, Scene, link_counts, paint, radius},
    simulation::Simulation,
};
use crate::{browser, browser::use_size, state::use_app};
use leptos::{ev, html, prelude::*, task::spawn_local};
use model::{link::Graph, pdf::Point};
use wasm_bindgen::JsCast;

#[derive(Clone, Copy)]
enum Drag {
    Camera { from: Point },
    Node { index: usize, has_moved: bool },
}

#[component]
pub fn GraphView() -> impl IntoView {
    let app = use_app();
    let graph = RwSignal::new(Graph::default());
    let simulation = RwSignal::new(Simulation::new(0, Vec::new()));
    let camera = RwSignal::new(Camera { center: Point::default(), zoom: 1.0 });
    let hovered = RwSignal::new(None::<usize>);
    let drag = RwSignal::new(None::<Drag>);
    let container = NodeRef::<html::Div>::new();
    let canvas = NodeRef::<html::Canvas>::new();
    let size = use_size(container);
    let is_moving = StoredValue::new(false);

    // Starts over when documents or links were added or removed.
    Effect::new(move || {
        app.changed.track();
        let Some(project) = app.project() else { return };
        spawn_local(async move {
            match project.graph().await {
                Ok(found) if graph.try_with_untracked(|known| *known != found) == Some(true) => {
                    simulation.set(Simulation::new(found.nodes.len(), found.edges.clone()));
                    graph.set(found);
                    move_on(simulation, drag, is_moving);
                }
                Ok(_) => {}
                Err(error) => app.report(error),
            }
        });
    });
    Effect::new(move || {
        let size = size.get();
        let Some(canvas) = canvas.get() else { return };
        let ratio = browser::pixel_ratio();
        let (width, height) = ((size.0 * ratio) as u32, (size.1 * ratio) as u32);
        // Setting the size clears the canvas, even when it stays the same.
        if (canvas.width(), canvas.height()) != (width, height) {
            canvas.set_width(width);
            canvas.set_height(height);
        }
        let Some(pen) = canvas.get_context("2d").ok().flatten() else { return };
        graph.with(|graph| {
            simulation.with(|simulation| {
                if simulation.places.len() == graph.nodes.len() {
                    let scene = Scene {
                        graph,
                        simulation,
                        camera: camera.get(),
                        size,
                        pixel_ratio: ratio,
                        highlighted: hovered.get(),
                        is_dark: app.is_dark.get(),
                    };
                    paint(pen.unchecked_ref(), &scene);
                }
            })
        });
    });

    let position =
        move |event: &ev::MouseEvent| Point { x: f64::from(event.offset_x()), y: f64::from(event.offset_y()) };
    let node_at = move |point: Point| {
        let at = camera.get_untracked().to_graph(point, size.get_untracked());
        graph.with_untracked(|graph| {
            simulation.with_untracked(|simulation| {
                let counts = link_counts(graph);
                // A little larger than it looks, for shaky hands.
                let is_hit = |index: &usize| {
                    let place = simulation.places[*index];
                    (place.x - at.x).hypot(place.y - at.y) <= radius(counts[*index]) + 5.0 / camera.get_untracked().zoom
                };
                (0..simulation.places.len()).find(is_hit)
            })
        })
    };
    let start = move |event: ev::PointerEvent| {
        if let Some(canvas) = canvas.get_untracked() {
            let _ = canvas.set_pointer_capture(event.pointer_id());
        }
        let point = position(&event);
        drag.set(Some(match node_at(point) {
            Some(index) => Drag::Node { index, has_moved: false },
            None => Drag::Camera { from: point },
        }));
    };
    let pull = move |event: ev::PointerEvent| {
        let point = position(&event);
        match drag.get_untracked() {
            None => {
                let now = node_at(point);
                if hovered.get_untracked() != now {
                    hovered.set(now);
                }
            }
            Some(Drag::Camera { from }) => {
                camera.update(|camera| {
                    camera.center.x -= (point.x - from.x) / camera.zoom;
                    camera.center.y -= (point.y - from.y) / camera.zoom;
                });
                drag.set(Some(Drag::Camera { from: point }));
            }
            Some(Drag::Node { index, .. }) => {
                let place = camera.get_untracked().to_graph(point, size.get_untracked());
                simulation.update(|simulation| {
                    simulation.places[index] = place;
                    simulation.warm_up();
                });
                drag.set(Some(Drag::Node { index, has_moved: true }));
                move_on(simulation, drag, is_moving);
            }
        }
    };
    let release = move |event: ev::PointerEvent| {
        if let Some(Drag::Node { index, has_moved: false }) = drag.get_untracked()
            && let Some(path) = graph.with_untracked(|graph| graph.nodes.get(index).map(|node| node.path.clone()))
        {
            if event.ctrl_key() || event.meta_key() { app.open_beside(&path) } else { app.open(&path) }
        }
        drag.set(None);
    };
    let on_wheel = move |event: ev::WheelEvent| {
        event.prevent_default();
        let (point, size) = (position(&event), size.get_untracked());
        camera.update(|camera| {
            // The spot under the pointer stays under the pointer.
            let before = camera.to_graph(point, size);
            camera.zoom = (camera.zoom * (-event.delta_y() / 500.0).exp()).clamp(0.1, 5.0);
            let after = camera.to_graph(point, size);
            camera.center.x += before.x - after.x;
            camera.center.y += before.y - after.y;
        });
    };
    view! {
        <div class="graph" node_ref=container>
            <canvas
                class:over-node=move || hovered.get().is_some()
                aria-label="Graph of linked documents"
                node_ref=canvas
                on:pointerdown=start
                on:pointermove=pull
                on:pointerup=release
                on:pointerleave=move |_| hovered.set(None)
                on:wheel=on_wheel
            ></canvas>
            <Show when=move || graph.with(|graph| graph.edges.is_empty())>
                <p class="graph-hint">"Write [[ in a note to link it to another document. The links show up here."</p>
            </Show>
        </div>
    }
}

/// Animates until everything has found its place. Costs nothing after that.
fn move_on(simulation: RwSignal<Simulation>, drag: RwSignal<Option<Drag>>, is_moving: StoredValue<bool>) {
    if is_moving.try_get_value() != Some(false) {
        return;
    }
    is_moving.set_value(true);
    request_animation_frame(move || step(simulation, drag, is_moving));
}

fn step(simulation: RwSignal<Simulation>, drag: RwSignal<Option<Drag>>, is_moving: StoredValue<bool>) {
    let Some(is_settled) = simulation.try_with_untracked(Simulation::is_settled) else { return };
    if is_settled {
        return is_moving.set_value(false);
    }
    let held = match drag.get_untracked() {
        Some(Drag::Node { index, .. }) => Some(index),
        _ => None,
    };
    simulation.update(|simulation| {
        // Two steps per frame settle twice as fast and still look smooth.
        simulation.step(held);
        simulation.step(held);
    });
    request_animation_frame(move || step(simulation, drag, is_moving));
}
