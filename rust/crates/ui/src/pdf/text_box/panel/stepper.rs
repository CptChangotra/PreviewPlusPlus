//! Buttons that repeat while they are held down.

use crate::{
    browser::{capture_pointer, pause},
    widgets::{Glyph, Icon},
};
use leptos::{ev, prelude::*, task::spawn_local};
use std::time::Duration;

const FIRST_WAIT: Duration = Duration::from_millis(380);
const NEXT_WAIT: Duration = Duration::from_millis(75);

/// The keys that were held when the button was pressed.
#[derive(Clone, Copy)]
pub struct Held {
    pub shift: bool,
    pub alt: bool,
}

#[component]
pub fn Stepper(
    glyph: Glyph,
    label: &'static str,
    help: &'static str,
    #[prop(into)] disabled: Signal<bool>,
    #[prop(into)] step: Callback<Held>,
    /// Runs when the button is let go.
    #[prop(into)]
    done: Callback<()>,
) -> impl IntoView {
    // Which press is going on. Every one has its own number, so that an old one does not go on.
    let press = StoredValue::new(None::<u32>);
    let count = StoredValue::new(0);
    let start = move |event: ev::PointerEvent| {
        if event.button() != 0 || disabled.get_untracked() {
            return;
        }
        capture_pointer(&event);
        let held = Held { shift: event.shift_key(), alt: event.alt_key() };
        let mine = count.get_value() + 1;
        count.set_value(mine);
        press.set_value(Some(mine));
        step.run(held);
        spawn_local(async move {
            pause(FIRST_WAIT).await;
            while press.try_get_value().flatten() == Some(mine) && disabled.try_get_untracked() == Some(false) {
                step.run(held);
                pause(NEXT_WAIT).await;
            }
        });
    };
    let end = move || {
        if press.try_update_value(Option::take).flatten().is_some() {
            done.run(());
        }
    };
    let on_key = move |event: ev::KeyboardEvent| {
        if matches!(event.key().as_str(), "Enter" | " ") {
            event.prevent_default();
            step.run(Held { shift: event.shift_key(), alt: event.alt_key() });
            done.run(());
        }
    };
    view! {
        <button
            type="button"
            class="format-button stepper"
            aria-label=label
            title=help
            disabled=disabled
            on:pointerdown=start
            on:pointerup=move |_| end()
            on:lostpointercapture=move |_| end()
            on:keydown=on_key
        >
            <Icon glyph small=true />
        </button>
    }
}

/// "12" or "12.5".
pub fn short(number: f64) -> String {
    if (number - number.round()).abs() < 0.05 { format!("{number:.0}") } else { format!("{number:.1}") }
}
