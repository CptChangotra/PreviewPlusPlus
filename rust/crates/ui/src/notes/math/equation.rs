//! The finished formula, below the source that is being written.
//!
//! Swift: showEquation in MathAssist.swift and SuggestionPanel.swift

use super::draw_pictures;
use crate::{browser::Debounce, notes::editor::Editor};
use latex::{Severity, check_note, formula_at, generate::boxes};
use leptos::{html, prelude::*, task::spawn_local};
use std::{ops::Range, time::Duration};

/// The picture is only as new as the last pause, which is less restless than one for every key.
const PAUSE: u64 = 150;
const MESSAGE: u64 = 1800;
/// Below this, the picture appears above the formula instead.
const HEIGHT: f64 = 130.0;

#[derive(Clone, Debug, PartialEq)]
struct Equation {
    latex: String,
    is_display: bool,
    range: Range<usize>,
}

/// What is known about the formula at the cursor.
enum State {
    None,
    /// Something in it is still empty.
    Unfinished,
    /// It is wrong for a moment, as on the way to `\alpha`.
    Wrong,
    Finished(Equation),
}

fn look(text: &str, cursor: usize) -> State {
    let Some(formula) = formula_at(text, cursor).filter(|formula| formula.is_closed) else { return State::None };
    let source = &text[formula.content.clone()];
    if source.trim().is_empty() || !boxes(text, cursor).is_empty() {
        return State::Unfinished;
    }
    let is_wrong = check_note(&text[formula.range.clone()]).iter().any(|problem| problem.severity == Severity::Error);
    if is_wrong {
        return State::Wrong;
    }
    State::Finished(Equation { latex: source.trim().to_owned(), is_display: formula.is_display, range: formula.range })
}

#[component]
pub fn EquationPopup(editor: Editor) -> impl IntoView {
    let document = editor.document;
    let shown = RwSignal::new(None::<Equation>);
    let is_news = RwSignal::new(false);
    // It had an empty place since the cursor went into it, so filling it is news.
    let had_gap = StoredValue::new(false);
    let (pause, message) = (Debounce::new(PAUSE), Debounce::new(MESSAGE));
    let now = move || {
        let cursor = document.cursor.get_untracked()?;
        let selection = editor.selection();
        let state = document.text.with_untracked(|text| look(text, cursor.min(text.len())));
        selection.is_empty().then_some(state)
    };
    let close = move || {
        pause.cancel();
        had_gap.set_value(false);
        if shown.with_untracked(Option::is_some) {
            shown.set(None);
        }
    };
    let look_again = move || match now() {
        Some(State::Finished(equation)) => {
            shown.set(Some(equation));
            if had_gap.try_update_value(std::mem::take) == Some(true) {
                is_news.set(true);
                message.run(move || is_news.set(false));
            }
        }
        Some(State::Wrong) => {}
        _ => close(),
    };
    // Only writing opens it.
    Effect::new(move |before: Option<u32>| {
        let times = editor.math.times_typed.get();
        if before.is_some_and(|before| before != times) {
            match now() {
                Some(State::Unfinished) => {
                    had_gap.set_value(true);
                    shown.set(None);
                }
                Some(State::Finished(_) | State::Wrong) => pause.run(look_again),
                _ => close(),
            }
        }
        times
    });
    // Leaving the formula closes it.
    Effect::new(move || {
        let cursor = document.cursor.get();
        let is_inside = |range: &Range<usize>| cursor.is_some_and(|at| range.start < at && at < range.end);
        if shown.with_untracked(|shown| shown.as_ref().is_some_and(|equation| !is_inside(&equation.range))) {
            close();
        }
    });
    let picture = NodeRef::<html::Div>::new();
    Effect::new(move || {
        shown.track();
        // The new source is put on the page after this.
        let draw = move || {
            if let Some(picture) = picture.get_untracked() {
                spawn_local(async move { draw_pictures(&picture).await });
            }
        };
        set_timeout(draw, Duration::ZERO);
    });
    let position = move || {
        editor.scrolls.track();
        let Some(range) = shown.with(|shown| shown.as_ref().map(|equation| equation.range.clone())) else {
            return String::new();
        };
        let (start, end) = (editor.caret_at(range.start), editor.caret_at(range.end));
        let height = window().inner_height().ok().and_then(|height| height.as_f64()).unwrap_or(f64::MAX);
        let left = format!("left: {}px", (start.left.min(end.left) - 14.0).max(4.0));
        let bottom = start.bottom.max(end.bottom);
        if bottom + HEIGHT > height {
            format!("{left}; bottom: {}px", height - start.top.min(end.top) + 4.0)
        } else {
            format!("{left}; top: {}px", bottom + 4.0)
        }
    };
    let is_open = move || shown.with(Option::is_some) && !editor.completion.is_open();
    view! {
        <Show when=is_open>
            <div class="popup equation" style=position node_ref=picture>
                {move || shown.get().map(|equation| view! {
                    <span data-latex=equation.latex data-inline=(!equation.is_display).then_some("")></span>
                })}
                <Show when=move || is_news.get()><small role="status">"equation ready!"</small></Show>
            </div>
        </Show>
    }
}
