use crate::{
    api,
    state::{Screen, use_app},
};
use leptos::{ev, html, prelude::*, task::spawn_local};
use model::app::APP_NAME;

#[component]
pub fn SignIn() -> impl IntoView {
    let app = use_app();
    let field = NodeRef::<html::Input>::new();
    let problem = RwSignal::new(String::new());
    let is_checking = RwSignal::new(false);
    let submit = move |event: ev::SubmitEvent| {
        event.prevent_default();
        let password = field.get_untracked().map(|field| field.value()).unwrap_or_default();
        is_checking.set(true);
        spawn_local(async move {
            let result = api::login(&password).await;
            is_checking.set(false);
            match result {
                Ok(()) => {
                    app.screen.set(Screen::Starting);
                    app.load();
                }
                Err(error) => problem.set(error.message),
            }
        });
    };
    view! {
        <form class="sign-in" on:submit=submit>
            <img src="/icon.png" alt="" width="72" height="72" />
            <h1>{APP_NAME}</h1>
            <label>
                "Password"
                <input type="password" name="password" autocomplete="current-password" autofocus required node_ref=field />
            </label>
            <button type="submit" class="primary" disabled=is_checking>"Sign in"</button>
            <p class="problem" role="alert">{problem}</p>
        </form>
    }
}
