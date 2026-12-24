//! The panel with all symbols and forms.

use super::{Sizing, draw_pictures};
use crate::{
    notes::editor::Editor,
    widgets::{Glyph, IconButton},
};
use latex::library::{Item, Template, groups, search};
use leptos::{ev, html, prelude::*, task::spawn_local};

const MAX_FOUND: usize = 60;

#[component]
pub fn Library(editor: Editor) -> impl IntoView {
    let chosen = RwSignal::new(0_usize);
    let query = RwSignal::new(String::new());
    let panel = NodeRef::<html::Section>::new();
    Effect::new(move || {
        chosen.track();
        query.track();
        // The buttons are put on the page after this.
        set_timeout(
            move || {
                if let Some(panel) = panel.get_untracked() {
                    spawn_local(async move { draw_pictures(&panel).await });
                }
            },
            std::time::Duration::ZERO,
        );
    });
    let insert_first = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "Enter" => {
            if let Some(found) = search(&query.get_untracked()).first() {
                insert(editor, found.item, event_position(&event));
            }
        }
        "Escape" => editor.focus(),
        _ => {}
    };
    view! {
        <section class="library" aria-label="Formulas and symbols" node_ref=panel>
            <div class="library-head">
                <div class="library-tabs" role="tablist">
                    {groups().iter().enumerate().map(|(index, group)| {
                        let is_chosen = move || chosen.get() == index && query.with(|query| query.trim().is_empty());
                        view! {
                            <button
                                type="button"
                                role="tab"
                                class="library-tab"
                                class:active=is_chosen
                                title=group.name
                                aria-label=group.name
                                aria-selected=move || is_chosen().to_string()
                                on:mousedown=|event| event.prevent_default()
                                on:click=move |_| { query.set(String::new()); chosen.set(index) }
                            ><span data-latex=group.icon></span></button>
                        }
                    }).collect_view()}
                </div>
                <input
                    type="search"
                    class="library-search"
                    placeholder="Search, such as “root” or “implies”"
                    aria-label="Search symbols"
                    prop:value=query
                    on:input=move |event| query.set(event_target_value(&event))
                    on:keydown=insert_first
                />
                <IconButton glyph=Glyph::Close label="Close" press=move |_| {
                    editor.document.app.change_settings(|settings| settings.notes.formula_library = false);
                    editor.focus();
                } />
            </div>
            <div class="library-body" on:mousedown=|event| event.prevent_default()>
                {move || {
                    let query = query.get();
                    if query.trim().is_empty() {
                        view! { <Sections editor index=chosen.get() /> }.into_any()
                    } else {
                        view! { <FoundItems editor query /> }.into_any()
                    }
                }}
            </div>
        </section>
    }
}

#[component]
fn Sections(editor: Editor, index: usize) -> impl IntoView {
    groups()[index]
        .sections
        .iter()
        .map(|section| {
            view! {
                <h3 class="library-title">{section.title}</h3>
                <div class="library-items">
                    {section.items.iter().map(|item| view! { <ItemButton editor item /> }).collect_view()}
                </div>
            }
        })
        .collect_view()
}

#[component]
fn FoundItems(editor: Editor, query: String) -> impl IntoView {
    let found = search(&query);
    if found.is_empty() {
        return view! { <p class="library-empty">"Nothing found. Try another word, such as “sum” or “arrow”."</p> }
            .into_any();
    }
    view! {
        <div class="library-items named">
            {found.iter().take(MAX_FOUND).map(|found| view! { <ItemButton editor item=found.item is_named=true /> }).collect_view()}
        </div>
    }
    .into_any()
}

#[component]
fn ItemButton(editor: Editor, item: &'static Item, #[prop(optional)] is_named: bool) -> impl IntoView {
    let label = item.label();
    let name = is_named.then(|| view! { <span class="library-name">{label.clone()}</span> });
    view! {
        <button
            type="button"
            class="library-item"
            title=format!("{label}\n{}", item.template())
            aria-label=label.clone()
            on:click=move |event| insert(editor, item, (event.client_x().into(), event.client_y().into()))
        >
            <span class="library-picture" data-latex=item.picture()></span>
            {name}
        </button>
    }
}

/// `position` is where to ask for the size of a table.
fn insert(editor: Editor, item: &'static Item, position: (f64, f64)) {
    match item.kind() {
        Template::Formula(template) => editor.insert_formula(template, None),
        Template::Table(environment) => {
            editor.math.sizing.set(Some(Sizing { environment: environment.to_owned(), query: None, position }));
        }
    }
}

/// Below the field in which a key was pressed.
fn event_position(event: &ev::KeyboardEvent) -> (f64, f64) {
    crate::browser::closest(event.target(), "input").map_or((0.0, 0.0), |field| {
        let bounds = field.get_bounding_client_rect();
        (bounds.left(), bounds.bottom() + 4.0)
    })
}
