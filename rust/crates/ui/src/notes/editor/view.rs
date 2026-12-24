//! The editor on the page.

use super::Editor;
use crate::{
    browser::on_selection_change,
    notes::{
        completion::CompletionList,
        editing::Change,
        embeds::is_in_embed,
        math::{EquationPopup, SizePicker},
        title::TitleField,
        vim::BlockCursor,
    },
};
use leptos::{ev, prelude::*};
use model::{document::DocumentKind, settings::LineNumbers};
use vim::Mode;
use wasm_bindgen::prelude::*;

#[wasm_bindgen(module = "/js/editor.js")]
extern "C" {
    #[wasm_bindgen(js_name = showCodeTools)]
    fn show_code_tools(editor: &web_sys::HtmlElement, target: Option<&web_sys::EventTarget>);
}

#[component]
pub fn EditorView(editor: Editor) -> impl IntoView {
    let document = editor.document;
    let app = document.app;
    let is_note = document.kind == DocumentKind::Markdown;
    editor.keep_drawn();
    on_selection_change(move || editor.selection_changed());
    let released = window_event_listener(ev::mouseup, move |event| editor.released(&event));
    on_cleanup(move || released.remove());
    let has_title = move || is_note && app.settings.with(|settings| settings.notes.show_title);
    let has_numbers = move || app.settings.with(|settings| settings.notes.line_numbers != LineNumbers::Off);
    let checks_spelling = move || is_note && app.settings.with(|settings| settings.notes.check_spelling);
    let point_at = move |target: Option<web_sys::EventTarget>| {
        if let Some(host) = editor.host.get_untracked() {
            show_code_tools(&host, target.as_ref());
        }
    };
    view! {
        <Show when=has_title><TitleField document /></Show>
        // Leptos takes no more than 26 attributes for one element, so the mouse has its own.
        <div
            class="editor-mouse"
            on:mousedown=move |event| editor.pressed(&event)
            on:mousemove=move |event| if event.buttons() == 0 { editor.released(&event) }
            on:mouseover=move |event| point_at(event.target())
            on:mouseleave=move |_| point_at(None)
            on:click=move |event| editor.clicked(&event)
            on:dragstart=move |event| editor.drag_started(&event)
            on:dragend=move |_| editor.dragged.set_value(None)
            on:dragover=|event| event.prevent_default()
            on:drop=move |event| editor.dropped(&event)
        >
            <div
                class="editor"
                class:styled=is_note
                class:rich=document.kind == DocumentKind::Rtf
                class:titled=has_title
                class:numbered=has_numbers
                class:commanded=move || editor.vim_mode().is_some_and(|mode| mode != Mode::Insert)
                contenteditable="true"
                role="textbox"
                aria-multiline="true"
                aria-label="Text"
                autocapitalize="off"
                spellcheck=move || checks_spelling().to_string()
                node_ref=editor.host
                on:beforeinput=move |event| editor.before_input(&event)
                on:compositionstart=move |_| editor.composition_started()
                on:compositionend=move |event| editor.composition_ended(&event.data().unwrap_or_default())
                on:keydown=move |event| if !is_in_embed(event.target()) && editor.key(&event) {
                    event.prevent_default();
                    event.stop_propagation();
                }
                on:focus=move |_| editor.focused()
                on:blur=move |_| editor.blurred()
                on:copy=move |event| { editor.copy(&event); }
                on:cut=move |event| editor.cut(&event)
                on:paste=move |event| editor.paste(&event)
            ></div>
            <BlockCursor editor />
        </div>
        <CompletionList editor />
        <EquationPopup editor />
        <SizePicker editor />
    }
}

impl Editor {
    /// Draws again whenever something else than typing changes how the text looks.
    fn keep_drawn(self) {
        let document = self.document;
        Effect::new(move |before: Option<u32>| {
            let times_loaded = document.replaced.get();
            let is_replaced = before != Some(times_loaded);
            if self.host.get().is_none() {
                return before.unwrap_or(0);
            }
            if is_replaced {
                self.replaced(times_loaded);
            }
            self.math.marks.track();
            self.matches.track();
            self.find.current.track();
            self.blocks.known.track();
            document.cursor.track();
            document.app.is_dark.track();
            document.rich.runs.track();
            if self.is_rich() {
                document.app.fonts.track_all();
            }
            document.app.settings.track();
            self.draw();
            times_loaded
        });
    }

    /// The text comes from the disk. What was written before can still be undone.
    fn replaced(self, times_loaded: u32) {
        let (can_undo, can_redo) = untrack(|| self.can_step());
        if let Some((text, runs)) = self.document.take_before().filter(|_| can_undo || can_redo) {
            let new = self.document.written();
            let selection = self.selected.get_value().range();
            let change = Change { range: 0..text.len(), text: new, selection: 0..0 };
            let looks = self.is_rich().then(|| (runs, self.document.rich.runs.get_untracked()));
            self.history.update(|history| history.record(&text, &change, looks, selection, false));
        }
        let length = self.document.text.with_untracked(|text| {
            // The same place may be in the middle of a letter now.
            let near = |place: usize| text.floor_char_boundary(place);
            self.selected.update_value(|selected| {
                (selected.anchor, selected.focus) = (near(selected.anchor), near(selected.focus));
            });
            text.len()
        });
        self.completion.close();
        // An empty note was opened to be written.
        if times_loaded == 1 && length == 0 {
            self.focus();
        }
    }

    fn focused(self) {
        // With a click, the cursor is yet to be placed.
        if self.press.with_value(Option::is_none) {
            self.moved();
            self.draw();
        }
    }

    fn blurred(self) {
        self.completion.close();
        self.document.cursor.set(None);
        self.draw();
    }
}
