//! A text field above a list that the arrow keys move through
//! (Swift: QuickOpenAddressBar.swift, SearchPaletteSurface).

mod frame;

pub use frame::{Hint, PaletteEmpty, PaletteFrame, Scope, show_nearest};

use crate::{
    state::use_app,
    widgets::{Glyph, Icon, Keycaps, TagCapsule},
};
use leptos::{ev, html, prelude::*};
use model::document::StatusTag;
use std::sync::Arc;

/// What was asked for with the click or key that chose something.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum How {
    Plain,
    /// A click with Ctrl or the middle button.
    NewTab,
    /// Ctrl and Enter.
    Beside,
}

#[derive(Clone)]
pub struct Choice {
    pub glyph: Glyph,
    pub title: String,
    pub detail: String,
    /// Shown at the right, such as a page number.
    pub hint: String,
    pub tag: Option<StatusTag>,
    pub choose: Arc<dyn Fn(How) + Send + Sync>,
}

impl PartialEq for Choice {
    fn eq(&self, other: &Self) -> bool {
        Arc::ptr_eq(&self.choose, &other.choose)
    }
}

/// The keys that open something in the other half of a split view.
pub const BESIDE: &str = "Ctrl ↩";

#[component]
pub fn Palette(
    #[prop(into)] scope: Signal<Scope>,
    #[prop(into)] placeholder: Signal<String>,
    query: RwSignal<String>,
    #[prop(into)] choices: Signal<Vec<Choice>>,
    /// What to say when there is nothing to choose.
    #[prop(into)]
    empty: Signal<String>,
    #[prop(into, optional)] help: ViewFn,
    /// The keys at the lower edge, and what they do.
    hints: &'static [Hint],
    /// Searches somewhere else, and what to call that.
    #[prop(optional_no_strip)]
    widen: Option<Callback<()>>,
    #[prop(into, optional)] widen_label: Signal<&'static str>,
) -> impl IntoView {
    let app = use_app();
    let selected = RwSignal::new(0_usize);
    let list = NodeRef::<html::Ul>::new();
    Effect::new(move || {
        choices.track();
        selected.set(0);
    });
    let help = StoredValue::new(help);
    let choose = move |index: usize, how: How| {
        if let Some(choice) = choices.with_untracked(|choices| choices.get(index).cloned()) {
            app.close_overlay();
            (choice.choose)(how);
        }
    };
    let step = move |by: isize| {
        let count = choices.with_untracked(Vec::len) as isize;
        if count > 0 {
            selected.update(|index| *index = (*index as isize + by).rem_euclid(count) as usize);
            show_nearest(list, selected.get_untracked());
        }
    };
    let row = move |(index, choice): (usize, Choice)| {
        view! {
            <li
                role="option"
                class="choice"
                class:selected=move || selected.get() == index
                aria-selected=move || (selected.get() == index).to_string()
                on:click=move |event: ev::MouseEvent| {
                    choose(index, if event.ctrl_key() || event.meta_key() { How::NewTab } else { How::Plain });
                }
                on:auxclick=move |event: ev::MouseEvent| if event.button() == 1 { choose(index, How::NewTab) }
            >
                <Icon glyph=choice.glyph />
                <span class="choice-text">
                    <strong>{choice.title}</strong>
                    {(!choice.detail.is_empty()).then(|| view! { <small>{choice.detail}</small> })}
                </span>
                {choice.tag.map(|tag| view! { <TagCapsule tag /> })}
                <span class="choice-hint">{choice.hint}</span>
            </li>
        }
    };
    let has_choices = move || choices.with(|choices| !choices.is_empty());
    let hint = move |(key, label): &'static Hint| {
        let keys = view! { <Keycaps keys=vec![(*key).to_owned()] />{*label} };
        if *key != BESIDE {
            return view! { <span class="palette-hint">{keys}</span> }.into_any();
        }
        let open = move |_| choose(selected.get_untracked(), How::Beside);
        view! { <button type="button" class="palette-hint" on:click=open>{keys}</button> }.into_any()
    };
    view! {
        <PaletteFrame
            scope
            placeholder
            query
            step
            submit=move |has_ctrl| choose(selected.get_untracked(), if has_ctrl { How::Beside } else { How::Plain })
            widen
            footer=move || view! {
                <Show when=has_choices>{hints.iter().map(hint).collect_view()}</Show>
                {widen.map(|widen| view! {
                    <button type="button" class="palette-hint" on:click=move |_| widen.run(())>
                        <Keycaps keys=vec!["⌫".to_owned()] />
                        {widen_label}
                    </button>
                })}
            }
        >
            <Show
                when=has_choices
                fallback=move || view! { <PaletteEmpty text=empty help=help.get_value() /> }
            >
                <ul class="palette-list" role="listbox" node_ref=list>
                    {move || choices.get().into_iter().enumerate().map(row).collect_view()}
                </ul>
            </Show>
        </PaletteFrame>
    }
}
