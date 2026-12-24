use crate::{
    state::use_app,
    widgets::{Dialog, Glyph, Icon, IconButton},
};
use leptos::{ev, html, prelude::*};

/// A key and what it does.
pub type Hint = (&'static str, &'static str);

/// What a palette looks through, on a capsule in front of the field.
#[derive(Clone, PartialEq)]
pub struct Scope {
    pub glyph: Glyph,
    pub name: String,
    /// Not in the colour of the workspace, because it goes beyond it.
    pub is_everything: bool,
    /// Shows that it can be taken away.
    pub has_cross: bool,
    pub hint: &'static str,
}

impl Default for Scope {
    fn default() -> Self {
        Self { glyph: Glyph::Books, name: String::new(), is_everything: false, has_cross: false, hint: "" }
    }
}

/// The field, the lines and the lower edge. What is between them are the children.
#[component]
pub fn PaletteFrame(
    #[prop(into)] scope: Signal<Scope>,
    #[prop(into)] placeholder: Signal<String>,
    query: RwSignal<String>,
    /// Goes up or down in the list.
    #[prop(into)]
    step: Callback<isize>,
    /// Enter, with whether Ctrl was held down.
    #[prop(into)]
    submit: Callback<bool>,
    /// What stands after the field.
    #[prop(into, optional)]
    extras: ViewFn,
    #[prop(into)] footer: ViewFn,
    /// Searches somewhere else: Backspace in the empty field, or a click on the capsule.
    #[prop(optional_no_strip)]
    widen: Option<Callback<()>>,
    children: Children,
) -> impl IntoView {
    let app = use_app();
    let field = NodeRef::<html::Input>::new();
    let on_key = move |event: ev::KeyboardEvent| {
        match event.key().as_str() {
            "ArrowDown" => step.run(1),
            "ArrowUp" => step.run(-1),
            "Enter" => submit.run(event.ctrl_key() || event.meta_key()),
            "Backspace" if !event.repeat() && query.with_untracked(String::is_empty) => match widen {
                Some(widen) => widen.run(()),
                None => return,
            },
            _ => return,
        }
        event.prevent_default();
    };
    let clear = move |_| {
        query.set(String::new());
        if let Some(field) = field.get_untracked() {
            let _ = field.focus();
        }
    };
    let capsule = move || {
        let Scope { glyph, name, is_everything, has_cross, hint } = scope.get();
        view! {
            <button
                type="button"
                class="palette-scope"
                class:everything=is_everything
                title=hint
                disabled=widen.is_none()
                on:click=move |_| widen.iter().for_each(|widen| widen.run(()))
            >
                <Icon glyph />
                <span>{name}</span>
                {has_cross.then(|| view! { <Icon glyph=Glyph::Close small=true /> })}
            </button>
        }
    };
    view! {
        <Dialog label=placeholder.get_untracked() class="palette" close=move |()| app.close_overlay()>
            <div class="palette-bar">
                {capsule}
                <input
                    type="text"
                    role="combobox"
                    aria-expanded="true"
                    aria-label=placeholder
                    placeholder=placeholder
                    autocomplete="off"
                    spellcheck="false"
                    autofocus
                    prop:value=query
                    node_ref=field
                    on:input=move |event| query.set(event_target_value(&event))
                    on:keydown=on_key
                />
                <Show when=move || query.with(|query| !query.is_empty())>
                    <IconButton glyph=Glyph::Close label="Clear Search" press=clear />
                </Show>
                {extras.run()}
            </div>
            {children()}
            <footer class="palette-foot">
                {footer.run()}
                <button type="button" class="palette-hint close" on:click=move |_| app.close_overlay()>
                    <kbd class="key">"Esc"</kbd>
                    "Close"
                </button>
            </footer>
        </Dialog>
    }
}

#[component]
pub fn PaletteEmpty(
    #[prop(into)] text: Signal<String>,
    #[prop(into, default = Signal::stored(Glyph::Search))] glyph: Signal<Glyph>,
    /// What can be done about it.
    #[prop(into, optional)]
    help: ViewFn,
) -> impl IntoView {
    view! {
        <div class="palette-empty">
            {move || view! { <Icon glyph=glyph.get() /> }}
            <p>{text}</p>
            {move || help.run()}
        </div>
    }
}

/// Scrolls the list just far enough to show one of its rows.
pub fn show_nearest(list: NodeRef<html::Ul>, index: usize) {
    if let Some(row) = list.get_untracked().and_then(|list| list.children().item(index as u32)) {
        let nearest = web_sys::ScrollIntoViewOptions::new();
        nearest.set_block(web_sys::ScrollLogicalPosition::Nearest);
        row.scroll_into_view_with_scroll_into_view_options(&nearest);
    }
}
