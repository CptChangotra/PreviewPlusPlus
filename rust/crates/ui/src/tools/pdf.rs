//! Marking, composing, signing and turning the pages of a PDF.

use super::section::{ChromeButton, ToolRow, ToolSection};
use crate::{
    browser::pointer,
    commands::Command,
    pdf::{Tool, Viewer},
    state::use_app,
    widgets::{Glyph, Icon, IconButton, Menu, MenuItem, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{
    pdf::{Figure, InkColor, MarkupStyle, PageStyle, SavedSignature},
    settings::{EraserMode, Settings},
};
use uuid::Uuid;

#[component]
pub fn PdfTools(viewer: Viewer) -> impl IntoView {
    let app = use_app();
    let is_armed = move |tool: Tool| viewer.tool.get() == Some(tool);
    let help = Signal::derive(move || {
        let is_locked = viewer.document.is_read_only();
        if is_locked { "This PDF is read-only or locked." } else { "" }.to_owned()
    });
    let arm = move |tool: Tool| view! { <ToolRow command=Command::Arm(tool) help /> };
    view! {
        <ToolSection title="Annotate" aside=move || view! { <Colors choose=move |color| viewer.choose_color(color) /> }>
            {MarkupStyle::ALL.map(|style| arm(Tool::Markup(style))).collect_view()}
            {arm(Tool::Note)}
            {arm(Tool::TextBox)}
            {arm(Tool::Ink)}
            <Show when=move || is_armed(Tool::Ink)>
                <SizeSlider
                    label="Brush Size"
                    range=(1.0, 20.0, 0.5)
                    get=|settings| settings.brush_size
                    set=|settings, size| settings.brush_size = size
                />
            </Show>
            {arm(Tool::Eraser)}
            <Show when=move || is_armed(Tool::Eraser)><EraserChoice /></Show>
            {Figure::ALL.map(|figure| arm(Tool::Figure(figure))).collect_view()}
        </ToolSection>

        <ToolSection title="Compose & Merge">
            {arm(Tool::Picture)}
            <div class="tool-buttons">
                {PageStyle::ALL.map(|style| view! {
                    <button
                        type="button"
                        class=match style {
                            PageStyle::Blank => "page-style",
                            PageStyle::Ruled => "page-style ruled",
                            PageStyle::Grid => "page-style grid",
                        }
                        title=move || Command::AddPage(style).hint(app, &format!("Insert {} Page", style.label()))
                        disabled=move || !Command::AddPage(style).is_available(app)
                        on:click=move |_| Command::AddPage(style).run(app)
                    >
                        <i></i>
                        {style.label()}
                    </button>
                }).collect_view()}
            </div>
            <ToolRow command=Command::SlideInPages />
            <ToolRow command=Command::MergePdf />
        </ToolSection>

        <ToolSection
            title="Sign PDF"
            aside=move || view! {
                <IconButton glyph=Glyph::Plus label="Draw New Signature" press=move |_| viewer.draw_signature() />
            }
        >
            <Signatures viewer help />
            <ToolRow
                command=Command::ImportSignature
                help="Use a PNG, photo or scan of your signature"
            />
        </ToolSection>

        <ToolSection title="Page & File">
            <ToolRow command=Command::RotateLeft help />
            <ToolRow command=Command::RotateRight help />
            <ToolRow command=Command::DeletePage help />
            {arm(Tool::Redact)}
            <Show when=move || app.capabilities.with(|capabilities| capabilities.ocr)>
                <ToolRow command=Command::RecognizeText />
            </Show>
            <ToolRow command=Command::Print />
        </ToolSection>
    }
}

/// The signatures that were saved, or the way to the first one.
#[component]
fn Signatures(viewer: Viewer, help: Signal<String>) -> impl IntoView {
    let app = use_app();
    let menu = PopupAt::new(None);
    let clicked = StoredValue::new(None::<Uuid>);
    let row = move |signature: SavedSignature| {
        let (id, name) = (signature.id, signature.name.clone());
        let signature = StoredValue::new(signature);
        let is_signing = move || signature.with_value(|signature| viewer.is_signing_with(signature));
        let title = move || if is_signing() { "Click Page to Sign".to_owned() } else { format!("Place “{name}”") };
        let open_menu = move |event: ev::MouseEvent| {
            event.prevent_default();
            clicked.set_value(Some(id));
            menu.set(Some(pointer(&event)));
        };
        view! {
            <button
                type="button"
                class="tool-row"
                class:active=is_signing
                title=help
                disabled=move || viewer.document.is_read_only()
                on:click=move |_| viewer.toggle_signature(signature.get_value())
                on:contextmenu=open_menu
            >
                <Icon glyph=Glyph::Signature />
                <span>{title}</span>
            </button>
        }
    };
    let saved = Memo::new(move |_| app.saved_signatures());
    view! {
        <Show
            when=move || !saved.with(Vec::is_empty)
            fallback=move || view! {
                <ToolRow
                    command=Command::Arm(Tool::Signature)
                    title=Signal::stored("Draw Signature…".to_owned())
                    help
                    press=move |()| viewer.draw_signature()
                />
            }
        >
            {move || saved.get().into_iter().map(row).collect_view()}
        </Show>
        <Menu at=menu>
            <MenuItem
                label="Delete Signature"
                danger=true
                press=move |()| if let Some(id) = clicked.get_value() { app.delete_signature(id) }
            />
        </Menu>
    }
}

/// The colour of whatever is drawn next, or of what is selected.
#[component]
pub fn Colors(#[prop(into)] choose: Callback<InkColor>) -> impl IntoView {
    let app = use_app();
    InkColor::TOOLS
        .map(|color| {
            let is_chosen = move || app.ink_color.get() == color;
            view! {
                <button
                    type="button"
                    class="color-dot"
                    class:active=is_chosen
                    style:background=color.css()
                    title=format!("{} (Alt+↑ / Alt+↓)", color.label())
                    aria-label=color.label()
                    aria-pressed=move || is_chosen().to_string()
                    on:click=move |_| choose.run(color)
                ></button>
            }
        })
        .collect_view()
}

/// Whole strokes, or only the parts that are touched.
#[component]
fn EraserChoice() -> impl IntoView {
    let app = use_app();
    let mode = Memo::new(move |_| app.settings.with(|settings| settings.eraser_mode));
    let button = move |option: EraserMode, title: &'static str| {
        view! {
            <ChromeButton
                title
                active=Signal::derive(move || mode.get() == option)
                press=move |()| app.change_settings(|settings| settings.eraser_mode = option)
            />
        }
    };
    view! {
        <div class="tool-buttons" role="group" aria-label="Eraser Mode">
            {button(EraserMode::Stroke, "Stroke")}
            {button(EraserMode::Partial, "Partial")}
        </div>
        <Show when=move || mode.get() == EraserMode::Partial>
            <SizeSlider
                label="Eraser Size"
                range=(4.0, 60.0, 1.0)
                get=|settings| settings.eraser_size
                set=|settings, size| settings.eraser_size = size
            />
        </Show>
    }
}

/// "Brush Size  2.5 pt", with a slider below. `range` is the least, the most and the step.
#[component]
fn SizeSlider(
    label: &'static str,
    range: (f64, f64, f64),
    get: fn(&Settings) -> f64,
    set: fn(&mut Settings, f64),
) -> impl IntoView {
    let app = use_app();
    let (least, most, step) = range;
    let size = Memo::new(move |_| app.settings.with(get));
    let change = move |event| {
        if let Ok(size) = event_target_value(&event).parse::<f64>() {
            app.change_settings(|settings| set(settings, size.clamp(least, most)));
        }
    };
    view! {
        <label class="tool-slider">
            <span>{label}</span>
            <output>{move || format!("{} pt", size.get())}</output>
            <input type="range" min=least max=most step=step prop:value=move || size.get().to_string() on:input=change />
        </label>
    }
}
