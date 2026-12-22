use crate::{
    state::{Prompt, Question, use_app},
    widgets::Dialog,
};
use leptos::{ev, html, prelude::*};

#[component]
pub fn PromptDialog(prompt: Prompt) -> impl IntoView {
    let app = use_app();
    let field = NodeRef::<html::Input>::new();
    let submit = move |event: ev::SubmitEvent| {
        event.prevent_default();
        let value = field.get_untracked().map(|field| field.value()).unwrap_or_default();
        app.close_overlay();
        (prompt.submit)(value);
    };
    view! {
        <Dialog label=prompt.title.clone() class="small" close=move |()| app.close_overlay()>
            <form on:submit=submit>
                <h2>{prompt.title}</h2>
                <input
                    type="text"
                    name="name"
                    aria-label="Name"
                    autocomplete="off"
                    required
                    value=prompt.value
                    node_ref=field
                    on:focus=move |_| if let Some(field) = field.get_untracked() { field.select() }
                />
                <div class="dialog-buttons">
                    <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                    <button type="submit" class="primary">{prompt.action}</button>
                </div>
            </form>
        </Dialog>
    }
}

#[component]
pub fn QuestionDialog(question: Question) -> impl IntoView {
    let app = use_app();
    let confirm = move |_| {
        app.close_overlay();
        (question.confirmed)(());
    };
    view! {
        <Dialog label=question.title.clone() class="small" close=move |()| app.close_overlay()>
            <h2>{question.title}</h2>
            <p>{question.text}</p>
            <div class="dialog-buttons">
                <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                <button type="button" class="primary" autofocus on:click=confirm>{question.action}</button>
            </div>
        </Dialog>
    }
}
