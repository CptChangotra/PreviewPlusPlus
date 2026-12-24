//! How a search compares (Swift: FindOptionsControls.swift). All searches of a window share it.

use leptos::{ev, prelude::*};
use model::search::FindOptions;

/// The symbol and name of an option, its key with Ctrl and Alt, how to read it and how to flip it.
type Switch = (&'static str, &'static str, &'static str, fn(&FindOptions) -> bool, fn(&mut FindOptions));

const SWITCHES: [Switch; 4] = [
    ("Aa", "Match Case", "c", |options| options.match_case, |options| options.match_case ^= true),
    ("Ab", "Whole Word", "w", |options| options.whole_word, |options| options.whole_word ^= true),
    (".*", "Regular Expression", "r", |options| options.regex, |options| options.regex ^= true),
    ("≈", "Relaxed Matching", "l", |options| options.relaxed, |options| options.relaxed ^= true),
];

#[component]
pub fn FindOptionsControls(options: RwSignal<FindOptions>) -> impl IntoView {
    let switch = move |(symbol, name, key, is_on, change): Switch| {
        view! {
            <button
                type="button"
                class="find-option"
                class:active=move || options.with(is_on)
                title=format!("{name} (Ctrl+Alt+{})", key.to_uppercase())
                aria-label=name
                aria-pressed=move || options.with(is_on).to_string()
                on:click=move |_| options.update(change)
            >{symbol}</button>
        }
    };
    view! { <span class="find-options">{SWITCHES.map(switch).collect_view()}</span> }
}

/// Flips the option a key stands for, and says whether there is one.
pub fn flip_option(options: RwSignal<FindOptions>, event: &ev::KeyboardEvent) -> bool {
    if !event.alt_key() || !(event.ctrl_key() || event.meta_key()) {
        return false;
    }
    let pressed = event.key().to_lowercase();
    let found = SWITCHES.iter().find(|(_, _, key, ..)| *key == pressed);
    found.inspect(|(.., change)| options.update(change)).is_some()
}
