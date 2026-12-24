//! The soft light around the dots.
//!
//! It is painted once for each colour and then only copied. Hundreds of gradients in every picture
//! would be too slow.

use super::colors::css;
use std::{cell::RefCell, collections::HashMap, f64::consts::TAU};
use wasm_bindgen::JsCast;
use web_sys::{CanvasRenderingContext2d, HtmlCanvasElement};

const RADIUS: f64 = 48.0;
/// Where the light begins, as a part of its reach.
const START: f64 = 0.14;

#[derive(Default)]
pub struct Halos {
    painted: RefCell<HashMap<(u8, u8, u8), Option<HtmlCanvasElement>>>,
}

impl Halos {
    pub fn copy(&self, pen: &CanvasRenderingContext2d, color: (u8, u8, u8), left: f64, top: f64, size: f64) {
        let mut painted = self.painted.borrow_mut();
        if let Some(halo) = painted.entry(color).or_insert_with(|| paint(color)) {
            let _ = pen.draw_image_with_html_canvas_element_and_dw_and_dh(halo, left, top, size, size);
        }
    }
}

fn paint(color: (u8, u8, u8)) -> Option<HtmlCanvasElement> {
    let canvas: HtmlCanvasElement = leptos::prelude::document().create_element("canvas").ok()?.dyn_into().ok()?;
    let side = RADIUS as u32 * 2;
    canvas.set_width(side);
    canvas.set_height(side);
    let pen: CanvasRenderingContext2d = canvas.get_context("2d").ok()??.dyn_into().ok()?;
    let light = pen.create_radial_gradient(RADIUS, RADIUS, RADIUS * START, RADIUS, RADIUS, RADIUS).ok()?;
    let (red, green, blue) = color;
    for (at, strength) in [(0.0, 1.0), (0.45, 0.35), (1.0, 0.0)] {
        light.add_color_stop(at, &format!("rgb({red} {green} {blue} / {strength})")).ok()?;
    }
    pen.set_fill_style_str(&css(color));
    pen.set_fill_style_canvas_gradient(&light);
    pen.begin_path();
    pen.arc(RADIUS, RADIUS, RADIUS, 0.0, TAU).ok()?;
    pen.fill();
    Some(canvas)
}
