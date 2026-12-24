use super::{
    drawing::{Scene, paint},
    keyboard::{Change, Press, Scroll, press},
    metrics::Metrics,
    pointer::Pointer,
    scrollbar::Scrollbar,
    selection::Selection,
    theme::Theme,
};
use crate::{
    api,
    browser::{self, Debounce, use_size},
    state::{App, use_app},
    terminal::{PlacementItems, Shell},
    widgets::{Glyph, Icon, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, html, prelude::*, task::spawn_local};
use model::terminal::TerminalSettings;
use terminal::{
    Emulator,
    keys::{self, Held},
};
use wasm_bindgen::JsCast;
use web_sys::CanvasRenderingContext2d;

/// One shell on screen. Copying it is free.
#[derive(Clone, Copy)]
pub struct View {
    pub app: App,
    pub shell: Shell,
    pub metrics: RwSignal<Metrics>,
    pub selection: RwSignal<Option<Selection>>,
    pub size: Signal<(f64, f64)>,
    pub pointer: StoredValue<Pointer>,
    /// The drag selects single characters, whose edges count, not words or lines.
    pub is_by_character: StoredValue<bool>,
    has_focus: RwSignal<bool>,
    /// What an input method is still composing.
    composed: RwSignal<String>,
    pub menu: PopupAt,
    pub canvas: NodeRef<html::Canvas>,
    pub keys: NodeRef<html::Textarea>,
}

#[component]
pub fn ShellScreen(shell: Shell) -> impl IntoView {
    let app = use_app();
    let container = NodeRef::<html::Div>::new();
    let view = View {
        app,
        shell,
        metrics: RwSignal::default(),
        selection: RwSignal::new(None),
        size: use_size(container),
        pointer: StoredValue::default(),
        is_by_character: StoredValue::new(true),
        has_focus: RwSignal::new(false),
        composed: RwSignal::default(),
        menu: PopupAt::new(None),
        canvas: NodeRef::new(),
        keys: NodeRef::new(),
    };
    view.keep_measured();
    view.keep_sized();
    view.keep_drawn();
    view.keep_focus();
    on_cleanup(move || view.stop_scrolling());
    let on_input = move |event: ev::Event| {
        if !event.unchecked_ref::<web_sys::InputEvent>().is_composing() {
            view.take_text();
        }
    };
    let on_paste = move |event: ev::ClipboardEvent| {
        event.prevent_default();
        view.insert(event.clipboard_data());
    };
    let on_drop = move |event: ev::DragEvent| {
        event.prevent_default();
        event.stop_propagation();
        view.insert(event.data_transfer());
        app.focus_terminal();
    };
    let failure = move || {
        shell.failure.get().map(|failure| {
            view! {
                <div class="terminal-failure">
                    <Icon glyph=Glyph::Terminal />
                    <h3>"No Terminal"</h3>
                    <p>{failure}</p>
                </div>
            }
        })
    };
    // Where the input method shows its suggestions.
    let cursor = move || {
        shell.changes.track();
        let (row, column) = shell.read(Emulator::cursor).unwrap_or_default();
        view.metrics.with(|metrics| metrics.area(column, row, 1))
    };
    view! {
        <div class="terminal-screen" node_ref=container on:dragover=|event| event.prevent_default() on:drop=on_drop>
            <canvas
                node_ref=view.canvas
                on:mousedown=move |event| view.pressed(&event)
                on:pointerdown=move |event| browser::capture_pointer(&event)
                on:pointermove=move |event| view.moved(&event)
                on:pointerup=move |event| view.released(&event)
                on:wheel=move |event| view.wheel(&event)
                on:contextmenu=move |event| {
                    event.prevent_default();
                    view.menu.set(Some(browser::pointer(&event)));
                }
            ></canvas>
            <textarea
                class="terminal-keys"
                node_ref=view.keys
                aria-label="Terminal"
                autocomplete="off"
                autocapitalize="off"
                spellcheck="false"
                style:left=move || format!("{}px", cursor().left)
                style:top=move || format!("{}px", cursor().top)
                style:height=move || format!("{}px", cursor().height)
                on:keydown=move |event| view.key(&event)
                on:input=on_input
                on:compositionupdate=move |event: ev::CompositionEvent| {
                    view.composed.set(event.data().unwrap_or_default());
                }
                on:compositionend=move |_| {
                    view.composed.set(String::new());
                    view.take_text();
                }
                on:paste=on_paste
                on:focus=move |_| view.focus_changed(true)
                on:blur=move |_| view.focus_changed(false)
            ></textarea>
            <Scrollbar view />
            {failure}
            <Menu at=view.menu>
                <MenuItem
                    label="Copy"
                    disabled=Signal::derive(move || view.selected_text().is_none())
                    press=move |()| view.copy()
                />
                <MenuItem label="Paste" press=move |()| view.paste() />
                <MenuItem label="Select All" press=move |()| view.select_all() />
                <MenuItem label="Clear" press=move |()| view.clear() />
                <MenuLine />
                <PlacementItems />
            </Menu>
        </div>
    }
}

impl View {
    // What it looks like.

    fn pen(self) -> Option<CanvasRenderingContext2d> {
        self.canvas.get()?.get_context("2d").ok()??.dyn_into().ok()
    }

    fn keep_measured(self) {
        let size = Memo::new(move |_| self.app.terminals.layout.with(|layout| layout.font_size));
        Effect::new(move || {
            let (Some(pen), Some(canvas)) = (self.pen(), self.canvas.get()) else { return };
            let metrics = Metrics::measure(&pen, browser::font_family(&canvas), size.get(), browser::pixel_ratio());
            self.metrics.set(metrics);
        });
    }

    /// A program repaints its whole screen at every new size, so this waits until a drag pauses.
    fn keep_sized(self) {
        let calm = Debounce::new(40);
        let grid = Memo::new(move |_| {
            let (width, height) = self.size.get();
            // There is nothing to lay out for while the panel slides in or out.
            let is_large_enough = width > 80.0 && height > 40.0;
            self.metrics.with(|metrics| (is_large_enough && metrics.width > 0.0).then(|| metrics.grid((width, height))))
        });
        Effect::new(move |has_sized: Option<bool>| {
            let Some((columns, rows)) = grid.get() else { return has_sized.unwrap_or_default() };
            let resize = move || {
                self.selection.set(None);
                self.shell.resize(columns, rows);
            };
            if has_sized == Some(true) {
                calm.run(resize)
            } else {
                resize()
            }
            true
        });
    }

    fn keep_drawn(self) {
        Effect::new(move || {
            let theme = Theme::new(self.app.is_dark.get());
            self.shell.report_colors(theme.foreground, theme.background);
        });
        Effect::new(move || {
            self.shell.changes.track();
            let (size, selection) = (self.size.get(), self.selection.get());
            let (Some(canvas), Some(pen)) = (self.canvas.get(), self.pen()) else { return };
            let pixel_ratio = browser::pixel_ratio();
            let pixels = ((size.0 * pixel_ratio) as u32, (size.1 * pixel_ratio) as u32);
            // Setting the size clears the canvas, even when it stays the same.
            if (canvas.width(), canvas.height()) != pixels {
                canvas.set_width(pixels.0);
                canvas.set_height(pixels.1);
            }
            let (above, composed, has_focus) = (self.shell.above.get(), self.composed.get(), self.has_focus.get());
            let theme = Theme::new(self.app.is_dark.get());
            let selection_color = browser::style_value(&canvas, "--terminal-selection");
            self.metrics.with(|metrics| {
                self.shell.read(|screen| {
                    let scene = Scene {
                        screen,
                        metrics,
                        theme,
                        size,
                        pixel_ratio,
                        // The scrollback can have become shorter.
                        above: if screen.is_alternate() { 0 } else { above.min(screen.history()) },
                        selection: selection.filter(|selection| selection.start.line >= screen.first_line()),
                        selection_color: &selection_color,
                        composed: &composed,
                        has_focus,
                    };
                    paint(&pen, &scene);
                });
            });
        });
    }

    // The keyboard.

    fn keep_focus(self) {
        Effect::new(move || {
            if let Some(keys) = self.keys.get().filter(|_| self.app.terminals.wants_focus.get()) {
                self.app.terminals.wants_focus.set(false);
                browser::focus_in_place(&keys);
            }
        });
    }

    fn focus_changed(self, has_focus: bool) {
        self.has_focus.set(has_focus);
        if self.shell.read(|screen| screen.modes().focus_reports) {
            self.shell.send(if has_focus { b"\x1B[I".to_vec() } else { b"\x1B[O".to_vec() });
        }
    }

    fn key(self, event: &ev::KeyboardEvent) {
        // The input method is choosing, or the key belongs to the desktop.
        if event.is_composing() || event.meta_key() {
            return;
        }
        let held = Held { shift: event.shift_key(), alt: event.alt_key(), ctrl: event.ctrl_key() };
        let (modes, is_alternate, rows) =
            self.shell.read(|screen| (screen.modes(), screen.is_alternate(), screen.rows() as isize));
        match press(&event.key(), held, modes, is_alternate) {
            // The app listens further out.
            Press::App => return,
            Press::Text => return event.stop_propagation(),
            Press::Send(bytes) => self.type_in(bytes),
            Press::Nothing => {}
            Press::Copy => self.copy(),
            Press::Paste => self.paste(),
            Press::SelectAll => self.select_all(),
            Press::Clear => self.clear(),
            Press::Close => self.app.close_terminal(self.shell),
            Press::FontSize(change) => {
                self.app.terminals.layout.update(|layout| {
                    layout.set_font_size(match change {
                        Change::Larger => layout.font_size + 1.0,
                        Change::Smaller => layout.font_size - 1.0,
                        Change::Usual => TerminalSettings::FONT_SIZE,
                    });
                });
                self.app.keep_terminal_layout();
            }
            Press::Scroll(to) => self.scroll(match to {
                Scroll::PageUp => rows - 1,
                Scroll::PageDown => 1 - rows,
                Scroll::Top => isize::MAX,
                Scroll::Bottom => isize::MIN,
            }),
        }
        event.prevent_default();
        event.stop_propagation();
    }

    /// Sends what the keyboard or an input method has written.
    fn take_text(self) {
        let Some(keys) = self.keys.get_untracked() else { return };
        let text = keys.value();
        keys.set_value("");
        if !text.is_empty() {
            self.type_in(text.into_bytes());
        }
    }

    pub fn type_in(self, bytes: Vec<u8>) {
        self.selection.set(None);
        self.shell.above.set(0);
        self.shell.send(bytes);
    }

    /// Positive goes up, to older output.
    pub fn scroll(self, lines: isize) {
        let history = self.shell.read(|screen| if screen.is_alternate() { 0 } else { screen.history() });
        let next = self.shell.above.get_untracked().saturating_add_signed(lines).min(history);
        if next != self.shell.above.get_untracked() {
            self.shell.above.set(next);
        }
    }

    // The clipboard.

    fn selected_text(self) -> Option<String> {
        let selection = self.selection.get()?;
        self.shell.read(|screen| selection.text(screen))
    }

    fn copy(self) {
        if let Some(text) = untrack(|| self.selected_text()) {
            browser::copy_text(&text);
        }
    }

    fn paste(self) {
        if let Some(keys) = self.keys.get_untracked() {
            browser::focus_in_place(&keys);
        }
        // This arrives as an event, together with files. Where a page may not do that, it can still
        // ask for the text.
        if !browser::paste_here() {
            spawn_local(async move {
                if let Some(text) = browser::pasted_text().await {
                    self.write(&text);
                }
            });
        }
    }

    fn write(self, text: &str) {
        let modes = self.shell.read(Emulator::modes);
        self.type_in(keys::paste(text, modes));
    }

    /// Takes over what was pasted or dropped. Files become their names.
    fn insert(self, data: Option<web_sys::DataTransfer>) {
        let Some(data) = data else { return };
        let files = browser::file_paths(&data.get_data("text/uri-list").unwrap_or_default());
        if files.is_empty() {
            return self.write(&data.get_data("text/plain").unwrap_or_default());
        }
        let names: Vec<String> = files.iter().map(|path| keys::quoted(path)).collect();
        self.write(&format!("{} ", names.join(" ")));
    }

    fn select_all(self) {
        self.selection.set(Some(self.shell.read(Selection::all)));
    }

    fn clear(self) {
        self.selection.set(None);
        self.shell.clear();
    }

    /// Opens the web address or file under the pointer. File names may end in `:line`.
    pub fn follow(self, line: usize, column: usize) {
        let cells = self.shell.read(|screen| {
            let line = screen.line(line)?;
            Some((0..screen.columns()).map(|column| screen.text_of(line.cell(column))).collect::<Vec<_>>())
        });
        let Some(target) = cells.and_then(|cells| terminal::link_at(&cells, column)) else { return };
        if ["http://", "https://", "mailto:"].iter().any(|scheme| target.to_lowercase().starts_with(scheme)) {
            return browser::open_externally(&target);
        }
        spawn_local(async move {
            match api::follow(&target, &self.shell.folder()).await {
                Ok(Some(file)) => self.app.open_files(vec![file]),
                Ok(None) => {}
                Err(error) => self.app.report(error),
            }
        });
    }
}
