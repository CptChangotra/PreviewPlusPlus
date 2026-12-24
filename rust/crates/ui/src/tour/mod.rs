//! The tour's card. It floats over the window, so that every step is tried on the real app.
//! The pane stays where it is and changes its size, while the steps slide through it.
//!
//! Swift: TutorialCardView.swift; `step` is TutorialStep in WorkspaceSessionController+Tutorial.swift.

mod step;

pub use step::Step;

use crate::{
    browser::use_size,
    state::use_app,
    widgets::{Glyph, Icon},
};
use leptos::{html, prelude::*};
use std::time::Duration;

/// How long a step takes to slide away, as in the styles.
const SLIDE: Duration = Duration::from_millis(350);

#[component]
pub fn TourCard() -> impl IntoView {
    let app = use_app();
    let is_running = Memo::new(move |_| app.tour.with(Option::is_some));
    move || is_running.get().then(|| view! { <Card /> })
}

#[component]
fn Card() -> impl IntoView {
    let app = use_app();
    // The step on screen, and before it the one that is leaving.
    let steps = RwSignal::new(Vec::<Step>::new());
    Effect::new(move || {
        let Some(step) = app.tour.get() else { return };
        steps.update(|steps| {
            steps.retain(|known| *known != step);
            steps.drain(..steps.len().saturating_sub(1));
            steps.push(step);
        });
        set_timeout(
            move || {
                steps
                    .try_update(|steps| steps.retain(|known| app.tour.get_untracked().is_none_or(|now| now == *known)));
            },
            SLIDE,
        );
    });
    let current = NodeRef::<html::Div>::new();
    let size = use_size(current);
    let height = move || Some(size.get().1).filter(|height| *height > 0.0).map(|height| format!("{height}px"));
    let progress = move || app.tour.get().unwrap_or(Step::Finish).progress();
    view! {
        <section class="tour" aria-label="Tour">
            <progress aria-label="Tour progress" value=progress></progress>
            <div class="tour-steps" style:height=height>
                <div class="tour-size" node_ref=current>
                    <For each=move || steps.get() key=|step| *step let:step>
                        <div class="tour-step" class:leaving=move || app.tour.get().is_some_and(|now| now != step)>
                            <StepView step />
                        </div>
                    </For>
                </div>
            </div>
        </section>
    }
}

#[component]
fn StepView(step: Step) -> impl IntoView {
    let app = use_app();
    let is_done = RwSignal::new(false);
    let start = untrack(|| step.signal(app));
    let has_changed = StoredValue::new(false);
    Effect::new(move || {
        let now = step.signal(app);
        if now != start {
            has_changed.set_value(true);
        }
        if step.is_done(start, now, has_changed.get_value()) {
            is_done.set(true);
        }
    });
    view! {
        <header>
            <h2>{step.title()}</h2>
            <Show when=move || is_done.get()>
                <span class="tour-done" role="status">
                    <Icon glyph=Glyph::CheckCircle />
                    "Done"
                </span>
            </Show>
        </header>
        <p>{move || step.instruction(app)}</p>
        <footer>
            <Buttons step />
        </footer>
    }
}

#[component]
fn Buttons(step: Step) -> impl IntoView {
    let app = use_app();
    match step {
        Step::Welcome => view! {
            <button on:click=move |_| app.end_tour()>"Skip"</button>
            <span class="space"></span>
            <button class="primary" on:click=move |_| app.start_tour()>"Start Tour"</button>
        }
        .into_any(),
        Step::Finish => view! {
            <button on:click=move |_| app.remove_practice()>"Remove Practice Workspace"</button>
            <span class="space"></span>
            <button class="primary" on:click=move |_| app.end_tour()>"Keep It"</button>
        }
        .into_any(),
        _ => view! {
            <button on:click=move |_| app.end_tour()>"End Tour"</button>
            <span class="space"></span>
            {(step != Step::Sidebar).then(|| view! { <button on:click=move |_| app.move_tour(-1)>"Back"</button> })}
            <button class="primary" on:click=move |_| app.move_tour(1)>"Next"</button>
        }
        .into_any(),
    }
}
