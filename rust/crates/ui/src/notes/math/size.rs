//! Asks how large a table should be.

use crate::{notes::editor::Editor, widgets::Popup};
use latex::generate::{first_size, has_columns, table};
use leptos::{ev, html, prelude::*};
use std::ops::Range;

const MOST: usize = 7;

#[derive(Clone, Debug, PartialEq)]
pub struct Sizing {
    pub environment: String,
    /// What was typed to find the table and will be replaced by it.
    pub query: Option<Range<usize>>,
    /// Where to ask, in window coordinates.
    pub position: (f64, f64),
}

#[component]
pub fn SizePicker(editor: Editor) -> impl IntoView {
    let at = RwSignal::new(None);
    Effect::new(move || {
        let position = editor.math.sizing.with(|sizing| sizing.as_ref().map(|sizing| sizing.position));
        if at.get_untracked() != position {
            at.set(position);
        }
    });
    Effect::new(move || {
        // The popup closes itself on a click elsewhere.
        if at.get().is_none() && editor.math.sizing.with_untracked(Option::is_some) {
            editor.math.sizing.set(None);
        }
    });
    view! {
        <Popup at class="table-size">
            {move || editor.math.sizing.get().map(|sizing| view! { <Cells editor sizing /> })}
        </Popup>
    }
}

#[component]
fn Cells(editor: Editor, sizing: Sizing) -> impl IntoView {
    let is_wide = has_columns(&sizing.environment);
    let size = RwSignal::new(first_size(&sizing.environment));
    let cells = NodeRef::<html::Div>::new();
    let sizing = StoredValue::new(sizing);
    let insert = move || {
        let (rows, columns) = size.get_untracked();
        let Sizing { environment, query, .. } = sizing.get_value();
        editor.math.sizing.set(None);
        editor.insert_formula(&table(&environment, rows, columns), query);
    };
    let on_key = move |event: ev::KeyboardEvent| {
        let step = |value: usize, step: isize| value.saturating_add_signed(step).clamp(1, MOST);
        match event.key().as_str() {
            "ArrowDown" => size.update(|size| size.0 = step(size.0, 1)),
            "ArrowUp" => size.update(|size| size.0 = step(size.0, -1)),
            "ArrowRight" if is_wide => size.update(|size| size.1 = step(size.1, 1)),
            "ArrowLeft" if is_wide => size.update(|size| size.1 = step(size.1, -1)),
            "Enter" | " " => insert(),
            "Escape" => {
                editor.math.sizing.set(None);
                editor.focus();
            }
            _ => return,
        }
        event.prevent_default();
        event.stop_propagation();
    };
    // The popup takes the focus itself when it opens.
    Effect::new(move || {
        if let Some(cells) = cells.get() {
            set_timeout(move || drop(cells.focus()), std::time::Duration::ZERO);
        }
    });
    let label = move || match size.get() {
        (1, _) if !is_wide => "1 line".to_owned(),
        (rows, _) if !is_wide => format!("{rows} lines"),
        (rows, columns) => format!("{rows} × {columns}"),
    };
    let columns = if is_wide { MOST } else { 1 };
    view! {
        <div
            class="table-cells"
            role="group"
            aria-label="Size of the table"
            tabindex="0"
            style:grid-template-columns=format!("repeat({columns}, 1fr)")
            node_ref=cells
            on:keydown=on_key
            // Keeps the cursor of the text visible.
            on:mousedown=|event| event.prevent_default()
        >
            {(1..=MOST).flat_map(|row| (1..=columns).map(move |column| (row, column))).map(|(row, column)| view! {
                <div
                    class="table-cell"
                    class:wide=!is_wide
                    class:chosen=move || { let size = size.get(); row <= size.0 && column <= size.1 }
                    on:mouseenter=move |_| size.set((row, column))
                    on:click=move |_| { size.set((row, column)); insert() }
                ></div>
            }).collect_view()}
        </div>
        <output class="table-size-label">{label}</output>
    }
}
