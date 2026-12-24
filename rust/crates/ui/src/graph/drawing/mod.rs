//! Paints the graph on a canvas (Swift: GraphRenderCanvas in WorkspaceGraphView.swift).

mod colors;
mod dots;
mod halo;
mod lines;
mod names;

use crate::browser;
use colors::Colors;
use graph::{Point, Stage};
use halo::Halos;
use std::f64::consts::TAU;
use wasm_bindgen::JsCast;
use web_sys::{CanvasRenderingContext2d, HtmlCanvasElement};

/// More dots than this do not glow.
const TOO_MANY_TO_GLOW: usize = 2000;

pub struct Painter {
    pen: CanvasRenderingContext2d,
    canvas: HtmlCanvasElement,
    halos: Halos,
}

pub struct Paint<'a> {
    pub size: (f64, f64),
    /// How many dots of the screen make one pixel of the page.
    pub ratio: f64,
    /// The note in front.
    pub current: Option<&'a str>,
    pub is_dark: bool,
    pub has_contrast: bool,
}

/// All that the parts of the picture need.
struct Picture<'a> {
    pen: &'a CanvasRenderingContext2d,
    halos: &'a Halos,
    stage: &'a Stage,
    paint: &'a Paint<'a>,
    colors: Colors,
    current: Option<usize>,
    focused: Option<usize>,
}

impl Painter {
    pub fn new(canvas: &HtmlCanvasElement) -> Option<Self> {
        let pen = canvas.get_context("2d").ok()??.dyn_into().ok()?;
        Some(Self { pen, canvas: canvas.clone(), halos: Halos::default() })
    }

    pub fn paint(&self, stage: &Stage, paint: &Paint<'_>) {
        let pen = &self.pen;
        let _ = pen.set_transform(paint.ratio, 0.0, 0.0, paint.ratio, 0.0, 0.0);
        pen.set_global_alpha(1.0);
        pen.clear_rect(0.0, 0.0, paint.size.0, paint.size.1);
        let nodes = &stage.snapshot.nodes;
        let current =
            paint.current.and_then(|path| nodes.iter().position(|node| node.path == path && !node.is_missing));
        let picture = Picture {
            pen,
            halos: &self.halos,
            stage,
            paint,
            colors: Colors::new(paint.is_dark, browser::style_value(&self.canvas, "background-color")),
            current,
            focused: stage.focused(),
        };
        picture.lines();
        picture.leaving();
        picture.dots();
        picture.names(&browser::font_family(&self.canvas));
        pen.set_global_alpha(1.0);
    }
}

impl Picture<'_> {
    fn circle(&self, center: Point, radius: f64) {
        self.pen.begin_path();
        let _ = self.pen.arc(center.x, center.y, radius, 0.0, TAU);
    }

    fn fill(&self, color: &str, strength: f64) {
        self.pen.set_global_alpha(strength.clamp(0.0, 1.0));
        self.pen.set_fill_style_str(color);
        self.pen.fill();
    }

    fn stroke(&self, color: &str, strength: f64, width: f64) {
        self.pen.set_global_alpha(strength.clamp(0.0, 1.0));
        self.pen.set_stroke_style_str(color);
        self.pen.set_line_width(width);
        self.pen.stroke();
    }

    fn count(&self) -> usize {
        self.stage.frame.centers.len()
    }

    /// Whether something at this distance around a point can be seen.
    fn is_visible(&self, center: Point, reach: f64) -> bool {
        let (width, height) = self.paint.size;
        let is_in = |at: f64, end: f64| at + reach >= 0.0 && at - reach <= end;
        is_in(center.x, width) && is_in(center.y, height)
    }

    /// Whether a dot has a ring and the strong colour.
    fn stands_out(&self, index: usize) -> bool {
        self.current == Some(index) || self.focused == Some(index) || self.stage.frame.matches[index]
    }

    fn is_neighbor(&self, index: usize) -> bool {
        self.focused.is_some_and(|focus| focus != index && self.stage.neighbors[focus].contains(&index))
    }

    /// Whoever searches sees the others only faintly.
    fn is_passed_over(&self, index: usize) -> bool {
        self.stage.is_searching()
            && !self.stage.frame.matches[index]
            && self.focused != Some(index)
            && !self.is_neighbor(index)
    }

    fn strength_of(&self, index: usize) -> f64 {
        self.stage.frame.opacity[index] * if self.is_passed_over(index) { 0.18 } else { 1.0 }
    }
}
