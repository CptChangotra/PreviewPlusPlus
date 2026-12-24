use super::{Find, FindOptionsControls, flip_option};
use crate::{
    browser::{self, Debounce},
    widgets::{Glyph, Icon, IconButton},
};
use leptos::{ev, html, prelude::*};

/// `step` shows the next match (`1`) or the one before (`-1`). A document may have its own idea of
/// what `enter` does, and of what is left to do when the bar closes.
#[component]
pub fn FindBar(
    find: Find,
    #[prop(into)] step: Callback<isize>,
    /// What the bar says while the document is looked through.
    #[prop(default = "Scanning…")]
    busy: &'static str,
    #[prop(optional, into)] enter: Option<Callback<()>>,
    #[prop(optional, into)] leave: Option<Callback<()>>,
) -> impl IntoView {
    let enter = enter.unwrap_or_else(|| Callback::new(move |()| step.run(1)));
    let leave = leave.unwrap_or_else(|| Callback::new(move |()| find.close()));
    view! {
        <Show when=move || find.is_open.get()>
            <OpenBar find busy step enter leave />
        </Show>
    }
}

#[component]
fn OpenBar(
    find: Find,
    busy: &'static str,
    step: Callback<isize>,
    enter: Callback<()>,
    leave: Callback<()>,
) -> impl IntoView {
    let field = NodeRef::<html::Input>::new();
    let pause = Debounce::new(180);
    Effect::new(move || {
        if let Some(field) = field.get()
            && find.takes_keys.get_value()
        {
            browser::take_keyboard(field.clone().into(), move |_| field.select());
        }
    });
    let count = move || match (find.query.with(|query| query.trim().is_empty()), find.total.get()) {
        _ if find.problem.with(Option::is_some) => "Invalid".to_owned(),
        (true, _) => String::new(),
        (_, None) => busy.to_owned(),
        (_, Some(0)) => "0 matches".to_owned(),
        (_, Some(total)) => format!("{} / {total}", find.current.get() + 1),
    };
    let on_key = move |event: ev::KeyboardEvent| {
        match event.key().to_lowercase().as_str() {
            "enter" if event.shift_key() => step.run(-1),
            "enter" => enter.run(()),
            "escape" => leave.run(()),
            _ if flip_option(find.options, &event) => {}
            _ => return,
        }
        event.prevent_default();
        event.stop_propagation();
    };
    let on_input = move |event| {
        let query = event_target_value(&event);
        pause.run(move || find.query.set(query));
    };
    let cannot_step = Signal::derive(move || find.total.get().unwrap_or(0) == 0);
    view! {
        <div class="floating-bar find-bar" role="search" on:keydown=on_key>
            <Icon glyph=Glyph::Search />
            <input
                type="text"
                aria-label="Find in Document"
                placeholder="Find in Document…"
                autocomplete="off"
                spellcheck="false"
                node_ref=field
                prop:value=find.query
                on:input=on_input
            />
            <FindOptionsControls options=find.options />
            <span class="find-count" aria-live="polite" title=move || find.problem.get()>{count}</span>
            <IconButton glyph=Glyph::ChevronUp label="Previous (Shift+Enter)" disabled=cannot_step press=move |_| step.run(-1) />
            <IconButton glyph=Glyph::ChevronDown label="Next (Enter)" disabled=cannot_step press=move |_| step.run(1) />
            <IconButton glyph=Glyph::Close label="Close (Esc)" press=move |_| leave.run(()) />
        </div>
    }
}
