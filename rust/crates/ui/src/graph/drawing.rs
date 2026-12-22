//! Paints the graph on a canvas.

use super::simulation::Simulation;
use model::{document::DocumentKind, link::Graph, pdf::Point};
use std::f64::consts::TAU;
use web_sys::CanvasRenderingContext2d;

/// Which part of the graph is visible.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Camera {
    /// The graph position at the centre of the canvas.
    pub center: Point,
    pub zoom: f64,
}

impl Camera {
    pub fn to_canvas(self, point: Point, size: (f64, f64)) -> Point {
        Point {
            x: (point.x - self.center.x) * self.zoom + size.0 / 2.0,
            y: (point.y - self.center.y) * self.zoom + size.1 / 2.0,
        }
    }

    pub fn to_graph(self, point: Point, size: (f64, f64)) -> Point {
        Point {
            x: (point.x - size.0 / 2.0) / self.zoom + self.center.x,
            y: (point.y - size.1 / 2.0) / self.zoom + self.center.y,
        }
    }
}

pub struct Scene<'a> {
    pub graph: &'a Graph,
    pub simulation: &'a Simulation,
    pub camera: Camera,
    pub size: (f64, f64),
    pub pixel_ratio: f64,
    /// The dot under the pointer. It and its neighbours stand out.
    pub highlighted: Option<usize>,
    pub is_dark: bool,
}

/// Documents with more links are larger.
pub fn radius(links: usize) -> f64 {
    4.5 + (links as f64).sqrt() * 1.8
}

pub fn link_counts(graph: &Graph) -> Vec<usize> {
    let mut counts = vec![0; graph.nodes.len()];
    for &(from, to) in &graph.edges {
        counts[from] += 1;
        counts[to] += 1;
    }
    counts
}

const fn color(kind: DocumentKind) -> &'static str {
    match kind {
        DocumentKind::Pdf => "#cf5d56",
        DocumentKind::Markdown => "#4b9b77",
        DocumentKind::Epub => "#a97bc4",
        DocumentKind::Image => "#d49a3f",
        DocumentKind::Text | DocumentKind::Json | DocumentKind::Graph => "#7d8b98",
    }
}

pub fn paint(pen: &CanvasRenderingContext2d, scene: &Scene<'_>) {
    let Scene { graph, simulation, camera, size, .. } = scene;
    let _ = pen.set_transform(scene.pixel_ratio, 0.0, 0.0, scene.pixel_ratio, 0.0, 0.0);
    pen.clear_rect(0.0, 0.0, size.0, size.1);
    let counts = link_counts(graph);
    let near = |index: usize| {
        let edges = graph.edges.iter();
        scene.highlighted.is_none_or(|center| {
            index == center || edges.clone().any(|&(a, b)| (a, b) == (index, center) || (a, b) == (center, index))
        })
    };
    let (line, text) = if scene.is_dark { ("#5b675f", "#d5ddd6") } else { ("#b4beb6", "#28322c") };

    for &(from, to) in &graph.edges {
        let is_lit = scene.highlighted.is_none_or(|center| from == center || to == center);
        let (a, b) = (camera.to_canvas(simulation.places[from], *size), camera.to_canvas(simulation.places[to], *size));
        pen.set_global_alpha(if is_lit { 0.9 } else { 0.2 });
        pen.set_stroke_style_str(line);
        pen.begin_path();
        pen.move_to(a.x, a.y);
        pen.line_to(b.x, b.y);
        pen.stroke();
    }
    pen.set_font("12px system-ui, sans-serif");
    pen.set_text_align("center");
    for (index, node) in graph.nodes.iter().enumerate() {
        let place = camera.to_canvas(simulation.places[index], *size);
        let is_near = near(index);
        let radius = radius(counts[index]) * camera.zoom.sqrt();
        pen.set_global_alpha(if is_near { 1.0 } else { 0.25 });
        pen.set_fill_style_str(color(node.kind));
        pen.begin_path();
        let _ = pen.arc(place.x, place.y, radius, 0.0, TAU);
        pen.fill();
        // Names would cover everything when zoomed out.
        if scene.highlighted.is_some() && is_near || camera.zoom > 0.75 {
            pen.set_fill_style_str(text);
            let _ = pen.fill_text(&node.title, place.x, place.y + radius + 14.0);
        }
    }
    pen.set_global_alpha(1.0);
}
