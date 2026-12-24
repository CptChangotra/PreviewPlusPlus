//! Draws a signature, or takes one from a picture (Swift: SignaturePadView.swift).

use crate::{
    api,
    browser::{self, choose_files, files_of, png_address},
    state::{Answer, use_app},
    widgets::Dialog,
};
use leptos::{ev, html, prelude::*, task::spawn_local};
use model::pdf::NewSignature;
use wasm_bindgen::JsCast;
use web_sys::{CanvasRenderingContext2d, File, HtmlCanvasElement};

/// The pad as it is shown, and how many dots each of its pixels has.
const PAD: (u32, u32) = (360, 140);
const SHARPNESS: u32 = 3;

#[component]
pub fn SignaturePad(done: Answer<NewSignature>) -> impl IntoView {
    let app = use_app();
    let canvas = NodeRef::<html::Canvas>::new();
    let name = RwSignal::new("My Signature".to_owned());
    // Points of the line being drawn. One point alone leaves nothing behind.
    let points = StoredValue::new(None::<usize>);
    let is_drawn = RwSignal::new(false);
    let imported = RwSignal::new(None::<String>);
    let problem = RwSignal::new(None::<String>);
    let is_empty = Memo::new(move |_| !is_drawn.get() && imported.with(Option::is_none));

    let clear = move || {
        if let Some((canvas, pen)) = canvas.get_untracked().and_then(with_pen) {
            pen.clear_rect(0.0, 0.0, f64::from(canvas.width()), f64::from(canvas.height()));
        }
        is_drawn.set(false);
        imported.set(None);
        problem.set(None);
    };
    let start = move |event: ev::PointerEvent| {
        if imported.with_untracked(Option::is_some) {
            clear();
        }
        let Some((canvas, pen)) = canvas.get_untracked().and_then(with_pen) else { return };
        let _ = canvas.set_pointer_capture(event.pointer_id());
        let (x, y) = position(&canvas, &event);
        pen.begin_path();
        pen.move_to(x, y);
        points.set_value(Some(1));
    };
    let draw = move |event: ev::PointerEvent| {
        let Some(count) = points.get_value() else { return };
        if let Some((canvas, pen)) = canvas.get_untracked().and_then(with_pen) {
            let (x, y) = position(&canvas, &event);
            pen.line_to(x, y);
            pen.stroke();
            points.set_value(Some(count + 1));
            is_drawn.set(true);
        }
    };
    let import = move |files: Vec<File>| {
        let Some(file) = files.into_iter().next() else { return };
        spawn_local(async move {
            match api::read_signature(&file).await {
                Ok(png) => {
                    clear();
                    imported.set(Some(browser::base64(&png)));
                }
                Err(error) => problem.set(Some(error.message)),
            }
        });
    };
    let save = move |event: ev::SubmitEvent| {
        event.prevent_default();
        let drawn = || {
            let address = canvas.get_untracked()?.to_data_url().ok()?;
            Some(address.split_once(',')?.1.to_owned())
        };
        let Some(png) = imported.get_untracked().or_else(drawn).filter(|_| !is_empty.get_untracked()) else { return };
        let name = name.with_untracked(|name| name.trim().to_owned());
        app.close_overlay();
        done(NewSignature { name: if name.is_empty() { "Signature".to_owned() } else { name }, png });
    };
    let hint = move || is_empty.get().then(|| view! { <p>"Sign here, or drop an image of your signature"</p> });
    view! {
        <Dialog label="Create Signature" class="signature" close=move |()| app.close_overlay()>
            <form on:submit=save>
                <h2>"Create Signature"</h2>
                <input
                    type="text"
                    placeholder="Signature label"
                    aria-label="Signature label"
                    prop:value=name
                    on:input=move |event| name.set(event_target_value(&event))
                />
                <div
                    class="signature-pad"
                    style=format!("width: {}px; height: {}px", PAD.0, PAD.1)
                    on:dragover=move |event| event.prevent_default()
                    on:drop=move |event| {
                        event.prevent_default();
                        event.stop_propagation();
                        import(files_of(event.data_transfer().and_then(|data| data.files())));
                    }
                >
                    {hint}
                    {move || imported.get().map(|png| view! { <img alt="Imported signature" src=png_address(&png) /> })}
                    <canvas
                        width=PAD.0 * SHARPNESS
                        height=PAD.1 * SHARPNESS
                        node_ref=canvas
                        on:pointerdown=start
                        on:pointermove=draw
                        on:pointerup=move |_| points.set_value(None)
                        on:pointercancel=move |_| points.set_value(None)
                    ></canvas>
                </div>
                {move || problem.get().map(|problem| view! { <p class="problem" role="alert">{problem}</p> })}
                <div class="dialog-buttons">
                    <button type="button" disabled=is_empty on:click=move |_| clear()>"Clear"</button>
                    <button
                        type="button"
                        title="Use a PNG, photo or scan of your signature"
                        on:click=move |_| choose_files("image/*", import)
                    >
                        "Import Image…"
                    </button>
                    <span></span>
                    <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                    <button type="submit" class="primary" disabled=is_empty>"Save Signature"</button>
                </div>
            </form>
        </Dialog>
    }
}

fn with_pen(canvas: HtmlCanvasElement) -> Option<(HtmlCanvasElement, CanvasRenderingContext2d)> {
    let pen: CanvasRenderingContext2d = canvas.get_context("2d").ok()??.dyn_into().ok()?;
    pen.set_line_width(3.0 * f64::from(SHARPNESS));
    pen.set_line_cap("round");
    pen.set_line_join("round");
    pen.set_stroke_style_str("#000000");
    Some((canvas, pen))
}

fn position(canvas: &HtmlCanvasElement, event: &ev::PointerEvent) -> (f64, f64) {
    let bounds = canvas.get_bounding_client_rect();
    let scale = f64::from(canvas.width()) / bounds.width().max(1.0);
    ((f64::from(event.client_x()) - bounds.left()) * scale, (f64::from(event.client_y()) - bounds.top()) * scale)
}
