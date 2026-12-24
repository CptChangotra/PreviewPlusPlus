//! Says what is wrong with a formula, one problem at a time.

use crate::notes::{editing::Change, editor::Editor};
use latex::{Fix, Severity};
use leptos::prelude::*;

#[component]
pub fn ProblemBar(editor: Editor) -> impl IntoView {
    let problems = editor.math.problems;
    // The one at the cursor, or else the next one.
    let current = Memo::new(move |before: Option<&usize>| {
        let cursor = editor.document.cursor.get();
        problems.with(|problems| {
            let next = cursor.and_then(|cursor| problems.iter().position(|problem| problem.range.end >= cursor));
            next.or(before.copied()).unwrap_or(0).min(problems.len().saturating_sub(1))
        })
    });
    let shown = move || problems.with(|problems| problems.get(current.get()).cloned());
    let go = move |step: isize| {
        let count = problems.with_untracked(Vec::len) as isize;
        let index = (current.get_untracked() as isize + step).rem_euclid(count.max(1)) as usize;
        if let Some(problem) = problems.with_untracked(|problems| problems.get(index).cloned()) {
            editor.show(problem.range);
        }
    };
    let position = move || format!("{} of {}", current.get() + 1, problems.with(Vec::len));
    let has_several = move || problems.with(Vec::len) > 1;
    // It must not cover the line it is about, which is where somebody is writing.
    Effect::new(move || {
        if shown().is_some() {
            request_animation_frame(move || editor.reveal());
        }
    });
    move || {
        shown().map(|problem| {
            let range = problem.range.clone();
            view! {
                <div
                    class="problem-bar"
                    class:hint=problem.severity == Severity::Hint
                    role="status"
                    // Keeps the cursor in the text.
                    on:mousedown=|event| event.prevent_default()
                >
                    <button type="button" class="problem-text" title="Show it in the text" on:click=move |_| editor.show(range.clone())>
                        {problem.message}
                    </button>
                    {problem.fix.map(|fix| {
                        let label = fix.label.clone();
                        view! { <button type="button" class="primary" on:click=move |_| apply(editor, &fix)>{label}</button> }
                    })}
                    <Show when=has_several>
                        <span class="problem-steps">
                            <button type="button" aria-label="Previous problem" title="Previous problem" on:click=move |_| go(-1)>"‹"</button>
                            <span>{position}</span>
                            <button type="button" aria-label="Next problem" title="Next problem" on:click=move |_| go(1)>"›"</button>
                        </span>
                    </Show>
                </div>
            }
        })
    }
}

fn apply(editor: Editor, fix: &Fix) {
    // Into the first box it adds, or behind the change.
    let cursor = fix.range.start + fix.text.find("{}").map_or(fix.text.len(), |position| position + 1);
    editor.apply(Change { range: fix.range.clone(), text: fix.text.clone(), selection: cursor..cursor });
    // It was no search for a symbol.
    editor.completion.close();
}
