//! Annotations as SVG, for the moment before the server has drawn them.
//!
//! The coordinates are those of the page, so the shapes scale with it.

use leptos::prelude::*;
use model::pdf::{
    AnnotationShape, Figure, InkColor, MarkupStyle, NOTE_SIZE, Point, Rect, TEXT_BOX_LEADING, TEXT_BOX_PADDING,
};

#[component]
pub fn Drawing(shape: AnnotationShape, color: InkColor) -> impl IntoView {
    let css = color.css();
    match shape {
        AnnotationShape::Markup { style, lines, .. } => {
            lines.into_iter().map(|line| markup(style, line, &css)).collect_view().into_any()
        }
        AnnotationShape::Note { at, .. } => {
            let bounds = Rect { x: at.x, y: at.y, width: NOTE_SIZE, height: NOTE_SIZE };
            view! { <Area bounds class="drawn-note" fill=css /> }.into_any()
        }
        AnnotationShape::TextBox { rect, text, font_size } => {
            let lines = text.lines().enumerate().map(|(index, line)| {
                let y = rect.y + TEXT_BOX_PADDING + font_size * (0.8 + TEXT_BOX_LEADING * index as f64);
                view! { <text x=rect.x + TEXT_BOX_PADDING y=y font-size=font_size fill=css.clone()>{line.to_owned()}</text> }
            });
            view! { {lines.collect_view()} <Area bounds=rect class="drawn-box" /> }.into_any()
        }
        AnnotationShape::Ink { strokes, width } => {
            view! { <path class="drawn-line" d=path(&strokes) stroke=css stroke-width=width /> }.into_any()
        }
        AnnotationShape::Figure { figure, start, end, width } => figure_view(figure, start, end, width, css),
        AnnotationShape::Picture { rect, png } => match png {
            Some(png) => view! {
                <image x=rect.x y=rect.y width=rect.width height=rect.height href=format!("data:image/png;base64,{png}") />
            }.into_any(),
            None => view! { <Area bounds=rect class="drawn-box" /> }.into_any(),
        },
        AnnotationShape::Other { .. } => ().into_any(),
    }
}

/// A plain rectangle, coloured by its class unless `fill` is given.
#[component]
pub fn Area(bounds: Rect, #[prop(into)] class: String, #[prop(optional, into)] fill: Option<String>) -> impl IntoView {
    view! { <rect class=class x=bounds.x y=bounds.y width=bounds.width height=bounds.height fill=fill /> }
}

fn markup(style: MarkupStyle, line: Rect, css: &str) -> AnyView {
    let y = match style {
        MarkupStyle::Highlight => {
            return view! { <Area bounds=line class="drawn-highlight" fill=css.to_owned() /> }.into_any();
        }
        MarkupStyle::Underline => line.bottom() - 1.0,
        MarkupStyle::Strikethrough => line.y + line.height / 2.0,
    };
    view! { <line x1=line.x y1=y x2=line.right() y2=y stroke=css.to_owned() stroke-width="1.2" /> }.into_any()
}

fn figure_view(figure: Figure, start: Point, end: Point, width: f64, css: String) -> AnyView {
    let bounds = Rect::spanning(start, end);
    match figure {
        Figure::Rectangle => view! {
            <rect class="drawn-line" x=bounds.x y=bounds.y width=bounds.width height=bounds.height stroke=css stroke-width=width />
        }.into_any(),
        Figure::Ellipse => view! {
            <ellipse
                class="drawn-line"
                cx=bounds.x + bounds.width / 2.0
                cy=bounds.y + bounds.height / 2.0
                rx=bounds.width / 2.0
                ry=bounds.height / 2.0
                stroke=css
                stroke-width=width
            />
        }.into_any(),
        Figure::Line => view! { <path class="drawn-line" d=path(&[vec![start, end]]) stroke=css stroke-width=width /> }.into_any(),
        Figure::Arrow => {
            let head = arrow_head(start, end, width);
            view! { <path class="drawn-line" d=path(&[vec![start, end], head]) stroke=css stroke-width=width /> }.into_any()
        }
    }
}

fn arrow_head(start: Point, end: Point, width: f64) -> Vec<Point> {
    let angle = (end.y - start.y).atan2(end.x - start.x);
    let length = 5.0 + 3.0 * width;
    let side = |turn: f64| Point { x: end.x - length * (angle + turn).cos(), y: end.y - length * (angle + turn).sin() };
    vec![side(0.45), end, side(-0.45)]
}

fn path(strokes: &[Vec<Point>]) -> String {
    let mut path = String::new();
    for stroke in strokes {
        for (index, point) in stroke.iter().enumerate() {
            let command = if index == 0 { 'M' } else { 'L' };
            path.push_str(&format!("{command}{:.2} {:.2}", point.x, point.y));
        }
        // A dot is a line to itself, which round ends make visible.
        if let [only] = stroke[..] {
            path.push_str(&format!("L{:.2} {:.2}", only.x, only.y));
        }
    }
    path
}
