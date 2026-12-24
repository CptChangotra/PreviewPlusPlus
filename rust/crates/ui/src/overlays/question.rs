use crate::{
    state::{Question, use_app},
    widgets::Dialog,
};
use leptos::prelude::*;

#[component]
pub fn QuestionDialog(question: Question) -> impl IntoView {
    let app = use_app();
    let Question { title, text, action, confirmed, other, cancelled, is_notice } = question;
    let has_other = other.is_some();
    let cancel = move || {
        app.close_overlay();
        cancelled.iter().for_each(|cancelled| cancelled(()));
    };
    let confirm = move |_| {
        app.close_overlay();
        confirmed(());
    };
    let other = other.map(|(label, chosen)| {
        let choose = move |_| {
            app.close_overlay();
            chosen(());
        };
        view! { <button type="button" on:click=choose>{label}</button> }
    });
    let close = cancel.clone();
    view! {
        // Three long buttons are easier to read below each other.
        <Dialog label=title.clone() class=if has_other { "small question choices" } else { "small question" } close=move |()| close()>
            <h2>{title}</h2>
            <p>{text}</p>
            <div class="dialog-buttons">
                {(!is_notice).then(|| view! { <button type="button" on:click=move |_| cancel()>"Cancel"</button> })}
                {other}
                <button type="button" class="primary" autofocus on:click=confirm>{action}</button>
            </div>
        </Dialog>
    }
}
