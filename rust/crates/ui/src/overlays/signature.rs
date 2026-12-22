//! Draws a signature. It is kept nowhere but in the PDF it is placed in.

use crate::{
    state::{Answer, use_app},
    widgets::Dialog,
};
use leptos::{ev, html, prelude::*};
use wasm_bindgen::JsCast;
use web_sys::{CanvasRenderingContext2d, HtmlCanvasElement};

const WIDTH: u32 = 1200;
const HEIGHT: u32 = 480;
/// Width divided by height.
pub const SIGNATURE_ASPECT: f64 = WIDTH as f64 / HEIGHT as f64;

#[component]
pub fn SignaturePad(done: Answer<String>) -> impl IntoView {
    let app = use_app();
    let canvas = NodeRef::<html::Canvas>::new();
    let is_drawing = RwSignal::new(false);
    let is_empty = RwSignal::new(true);
    let start = move |event: ev::PointerEvent| {
        let Some((canvas, pen)) = canvas.get_untracked().and_then(|canvas| Some((canvas.clone(), pen(&canvas)?)))
        else {
            return;
        };
        let _ = canvas.set_pointer_capture(event.pointer_id());
        let (x, y) = position(&canvas, &event);
        pen.begin_path();
        pen.move_to(x, y);
        is_drawing.set(true);
        is_empty.set(false);
    };
    let draw = move |event: ev::PointerEvent| {
        if !is_drawing.get_untracked() {
            return;
        }
        if let Some((canvas, pen)) = canvas.get_untracked().and_then(|canvas| Some((canvas.clone(), pen(&canvas)?))) {
            let (x, y) = position(&canvas, &event);
            pen.line_to(x, y);
            pen.stroke();
        }
    };
    let clear = move |_| {
        if let Some(pen) = canvas.get_untracked().and_then(|canvas| pen(&canvas)) {
            pen.clear_rect(0.0, 0.0, f64::from(WIDTH), f64::from(HEIGHT));
        }
        is_empty.set(true);
    };
    let place = move |_| {
        let picture = canvas.get_untracked().and_then(|canvas| canvas.to_data_url().ok());
        app.close_overlay();
        if let Some((_, png)) = picture.as_deref().and_then(|picture| picture.split_once(',')) {
            done(png.to_owned());
        }
    };
    view! {
        <Dialog label="Signature" class="wide" close=move |()| app.close_overlay()>
            <h2>"Sign here"</h2>
            <canvas
                class="signature"
                width=WIDTH
                height=HEIGHT
                node_ref=canvas
                on:pointerdown=start
                on:pointermove=draw
                on:pointerup=move |_| is_drawing.set(false)
                on:pointercancel=move |_| is_drawing.set(false)
            ></canvas>
            <div class="dialog-buttons">
                <button type="button" on:click=clear>"Clear"</button>
                <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                <button type="button" class="primary" disabled=is_empty on:click=place>"Use signature"</button>
            </div>
        </Dialog>
    }
}

fn pen(canvas: &HtmlCanvasElement) -> Option<CanvasRenderingContext2d> {
    let pen: CanvasRenderingContext2d = canvas.get_context("2d").ok()??.dyn_into().ok()?;
    pen.set_line_width(7.0);
    pen.set_line_cap("round");
    pen.set_line_join("round");
    pen.set_stroke_style_str("#15181f");
    Some(pen)
}

/// The canvas is shown smaller than it is, for sharp lines.
fn position(canvas: &HtmlCanvasElement, event: &ev::PointerEvent) -> (f64, f64) {
    let bounds = canvas.get_bounding_client_rect();
    let scale = f64::from(canvas.width()) / bounds.width().max(1.0);
    ((f64::from(event.client_x()) - bounds.left()) * scale, (f64::from(event.client_y()) - bounds.top()) * scale)
}
