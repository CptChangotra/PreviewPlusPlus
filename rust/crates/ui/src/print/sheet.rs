//! "Print Markdown": options at the left, the finished pages at the right
//! (Swift: MarkdownPrintSheetView.swift).

use super::{
    layout::{Source, lay_out},
    options::OptionsForm,
    printer,
};
use crate::{
    browser::{Debounce, use_size},
    notes::Editor,
    state::use_app,
    widgets::{Dialog, Glyph, Icon},
};
use futures_util::future::{AbortHandle, Abortable};
use leptos::{html, prelude::*, task::spawn_local};
use model::print::PrintOptions;
use web_sys::{Element, HtmlElement};

/// Pages, and what they were made with.
#[derive(Clone)]
struct Finished {
    options: PrintOptions,
    pages: Vec<HtmlElement>,
}

#[derive(Clone, Copy)]
struct Preview {
    source: StoredValue<Source>,
    options: RwSignal<PrintOptions>,
    finished: RwSignal<Option<Finished>, LocalStorage>,
    /// A share, and what is being done.
    progress: RwSignal<Option<(f64, String)>>,
    problem: RwSignal<Option<String>>,
    work: StoredValue<Option<AbortHandle>>,
}

impl Preview {
    fn new(source: Source, options: PrintOptions) -> Self {
        let preview = Self {
            source: StoredValue::new(source),
            options: RwSignal::new(options),
            finished: RwSignal::new_local(None),
            progress: RwSignal::new(None),
            problem: RwSignal::new(None),
            work: StoredValue::new(None),
        };
        on_cleanup(move || preview.stop());
        preview
    }

    fn is_current(self) -> bool {
        let made_with = self.finished.with(|finished| finished.as_ref().map(|finished| finished.options.clone()));
        self.options.with(|options| made_with.as_ref() == Some(options))
    }

    /// "Cancel" while pages are being made.
    fn stop(self) {
        if let Some(Some(work)) = self.work.try_update_value(Option::take) {
            work.abort();
        }
        self.progress.try_set(None);
    }

    fn start(self) {
        self.stop();
        self.problem.set(None);
        let (source, options) = (self.source.get_value(), self.options.get_untracked());
        let (handle, registration) = AbortHandle::new_pair();
        self.work.set_value(Some(handle));
        let work = async move {
            let step = |share: f64, what: &str| drop(self.progress.try_set(Some((share, what.to_owned()))));
            match lay_out(&source, &options, step).await {
                Ok(pages) => drop(self.finished.try_set(Some(Finished { options, pages }))),
                Err(error) => drop(self.problem.try_set(Some(error.message))),
            }
            self.progress.try_set(None);
        };
        spawn_local(async move {
            let _ = Abortable::new(work, registration).await;
        });
    }
}

#[component]
pub fn PrintSheet(editor: Editor) -> impl IntoView {
    let app = use_app();
    let document = editor.document;
    let source = Source {
        project: document.project,
        path: document.path.get_untracked(),
        text: document.text.get_untracked(),
        app_is_dark: app.is_dark.get_untracked(),
    };
    let preview = Preview::new(source, app.session.with_untracked(|session| session.print.clone()));
    let pause = Debounce::new(220);
    Effect::new(move |is_later: Option<()>| {
        let options = preview.options.get();
        if is_later.is_none() {
            return preview.start();
        }
        app.session.update(|session| session.print = options);
        preview.stop();
        if !untrack(|| preview.is_current()) {
            pause.run(move || preview.start());
        }
    });
    let print = move |_| {
        let Some(Finished { options, pages }) = preview.finished.get_untracked() else { return };
        let title = preview.source.with_value(|source| source.title(&options));
        let pages: Vec<Element> = pages.into_iter().map(Into::into).collect();
        printer::print(&pages, Some(options.sheet()), &title);
        app.close_overlay();
    };
    view! {
        <Dialog label="Print Markdown" class="print-dialog" close=move |()| app.close_overlay()>
            <div class="print-halves">
                <OptionsForm options=preview.options />
                <Pages preview />
            </div>
            <footer>
                {move || preview.problem.get().map(|problem| view! {
                    <p role="alert"><Icon glyph=Glyph::Warning small=true />{problem}</p>
                })}
                <div class="dialog-buttons">
                    <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                    <button type="button" class="primary" autofocus disabled=move || !preview.is_current() on:click=print>
                        "Print…"
                    </button>
                </div>
            </footer>
        </Dialog>
    }
}

/// The pages below each other, as wide as there is room.
#[component]
fn Pages(preview: Preview) -> impl IntoView {
    let area = NodeRef::<html::Div>::new();
    let size = use_size(area);
    let frames = move || {
        let Finished { options, pages } = preview.finished.get()?;
        let (width, height) = options.sheet();
        let frames = pages.into_iter().map(|page| {
            let frame = NodeRef::<html::Div>::new();
            Effect::new(move || {
                if let Some(frame) = frame.get() {
                    let _ = frame.append_child(&page);
                }
            });
            view! { <div class="preview-sheet" node_ref=frame></div> }
        });
        let scale = move || ((size.get().0 - 40.0) / width).max(0.1);
        Some(view! {
            <div
                class="preview-sheets"
                style=("--scale", move || scale().to_string())
                style=("--width", move || format!("{}px", width * scale()))
                style=("--height", move || format!("{}px", height * scale()))
            >
                {frames.collect_view()}
            </div>
        })
    };
    let count = move || preview.finished.with(|finished| finished.as_ref().map(|finished| finished.pages.len()));
    let is_empty = move || count().is_none() && preview.progress.with(Option::is_none);
    view! {
        <div class="print-preview">
            <div class="preview-area" node_ref=area tabindex="0" on:click=|event| event.prevent_default()>
                {frames}
                <Show when=is_empty>
                    <div class="preview-empty">
                        <Icon glyph=Glyph::RichDocument />
                        <h2>"No Preview Available"</h2>
                        <p>{move || preview.problem.get().unwrap_or_else(|| "Adjust print options to render preview.".into())}</p>
                    </div>
                </Show>
            </div>
            {move || count().map(|count| view! {
                <span class="preview-count">{if count == 1 { "1 page".to_owned() } else { format!("{count} pages") }}</span>
            })}
            {move || preview.progress.get().map(|(share, what)| view! {
                <div class="preview-progress" role="status">
                    <progress max="1" value=share.to_string()></progress>
                    <span>{what}</span>
                    <button type="button" class="small" on:click=move |_| preview.stop()>"Cancel"</button>
                </div>
            })}
        </div>
    }
}
