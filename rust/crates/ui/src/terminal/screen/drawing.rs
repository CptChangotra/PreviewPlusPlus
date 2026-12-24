//! Paints the grid on a canvas.

use super::{
    boxes::{self, Area},
    metrics::Metrics,
    selection::Selection,
    theme::{Theme, css},
};
use std::ops::Range;
use terminal::{CursorShape, Emulator, Flags, Line, Style};
use web_sys::CanvasRenderingContext2d;

pub struct Scene<'a> {
    pub screen: &'a Emulator,
    pub metrics: &'a Metrics,
    pub theme: Theme,
    pub size: (f64, f64),
    pub pixel_ratio: f64,
    /// How many lines above the newest output the view is.
    pub above: usize,
    pub selection: Option<Selection>,
    pub selection_color: &'a str,
    /// What an input method is still composing.
    pub composed: &'a str,
    pub has_focus: bool,
}

pub fn paint(pen: &CanvasRenderingContext2d, scene: &Scene<'_>) {
    let Scene { screen, metrics, theme, size, .. } = scene;
    let _ = pen.set_transform(scene.pixel_ratio, 0.0, 0.0, scene.pixel_ratio, 0.0, 0.0);
    pen.clear_rect(0.0, 0.0, size.0, size.1);
    let first = screen.screen_start().saturating_sub(scene.above);
    for row in 0..screen.rows() {
        let Some(line) = screen.line(first + row) else { continue };
        for (columns, style) in runs(line, screen.columns()) {
            if let Some(back) = theme.paint(style).back {
                pen.set_fill_style_str(&css(back, 1.0));
                metrics.area(columns.start, row, columns.len()).fill(pen);
            }
        }
        let selected = scene.selection.and_then(|selection| selection.columns(first + row, screen.columns()));
        if let Some(columns) = selected {
            pen.set_fill_style_str(scene.selection_color);
            metrics.area(columns.start, row, columns.len()).fill(pen);
        }
        for (columns, style) in runs(line, screen.columns()) {
            write(pen, scene, line, row, columns, style);
        }
    }
    if let Some((row, column)) = screen.cursor() {
        let row = row + scene.above;
        if row < screen.rows() {
            cursor(pen, scene, first + row, (row, column));
        }
    }
}

/// The stretches of a line that look the same.
fn runs(line: &Line, columns: usize) -> impl Iterator<Item = (Range<usize>, Style)> {
    let cells = &line.cells[..line.cells.len().min(columns)];
    let mut start = 0;
    cells.chunk_by(|a, b| a.style == b.style).map(move |run| {
        let columns = start..start + run.len();
        start = columns.end;
        (columns, run[0].style)
    })
}

fn write(
    pen: &CanvasRenderingContext2d,
    scene: &Scene<'_>,
    line: &Line,
    row: usize,
    columns: Range<usize>,
    style: Style,
) {
    if style.flags.contains(Flags::HIDDEN) {
        return;
    }
    let metrics = scene.metrics;
    let paint = scene.theme.paint(style);
    let color = css(paint.front, paint.alpha);
    let area = metrics.area(columns.start, row, columns.len());
    characters(pen, scene, line, row, columns, style, &color);
    let rule = |top: f64| Area { top: area.top + top, height: 1.0, ..area }.fill(pen);
    if style.flags.contains(Flags::UNDERLINE) {
        rule(metrics.baseline + 2.0);
    }
    if style.flags.contains(Flags::STRIKE) {
        rule((metrics.baseline - metrics.font_size * 0.28).round());
    }
}

fn characters(
    pen: &CanvasRenderingContext2d,
    scene: &Scene<'_>,
    line: &Line,
    row: usize,
    columns: Range<usize>,
    style: Style,
    color: &str,
) {
    pen.set_fill_style_str(color);
    pen.set_stroke_style_str(color);
    let mut has_font = false;
    for column in columns {
        let cell = line.cell(column);
        if cell.is_blank() || cell.width == 0 {
            continue;
        }
        let area = scene.metrics.area(column, row, 1);
        if cell.character().is_some_and(|character| boxes::draw(pen, character, area)) {
            continue;
        }
        if !has_font {
            has_font = true;
            let flags = style.flags;
            pen.set_font(&scene.metrics.font(flags.contains(Flags::BOLD), flags.contains(Flags::ITALIC)));
        }
        let _ = pen.fill_text(&scene.screen.text_of(cell), area.left, area.top + scene.metrics.baseline);
    }
}

fn cursor(pen: &CanvasRenderingContext2d, scene: &Scene<'_>, number: usize, (row, column): (usize, usize)) {
    let Scene { theme, metrics, screen, .. } = scene;
    if !scene.composed.is_empty() {
        return composed(pen, scene, metrics.area(column, row, 1));
    }
    let empty = Line::default();
    let line = screen.line(number).unwrap_or(&empty);
    let cell = line.cell(column);
    let area = metrics.area(column, row, usize::from(cell.width).max(1));
    if !scene.has_focus {
        pen.set_stroke_style_str(&css(theme.foreground, 0.55));
        pen.set_line_width(1.0);
        return pen.stroke_rect(area.left + 0.5, area.top + 0.5, area.width - 1.0, area.height - 1.0);
    }
    pen.set_fill_style_str(&css(theme.foreground, 1.0));
    match screen.cursor_shape() {
        CursorShape::Block => {
            area.fill(pen);
            characters(pen, scene, line, row, column..column + 1, cell.style, &css(theme.background, 1.0));
        }
        CursorShape::Bar => Area { width: 2.0, ..area }.fill(pen),
        CursorShape::Underline => Area { top: area.top + area.height - 2.0, height: 2.0, ..area }.fill(pen),
    }
}

/// Text that is not decided yet covers what is behind it.
fn composed(pen: &CanvasRenderingContext2d, scene: &Scene<'_>, at: Area) {
    let metrics = scene.metrics;
    pen.set_font(&metrics.font(false, false));
    let area = Area { width: pen.measure_text(scene.composed).map_or(at.width, |text| text.width()), ..at };
    pen.set_fill_style_str(&css(scene.theme.background, 1.0));
    area.fill(pen);
    pen.set_fill_style_str(&css(scene.theme.foreground, 1.0));
    let _ = pen.fill_text(scene.composed, area.left, area.top + metrics.baseline);
    Area { top: area.top + metrics.baseline + 2.0, height: 1.0, ..area }.fill(pen);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_line_falls_into_runs_of_one_style() {
        let mut screen = Emulator::new(10, 1);
        screen.feed(b"ab\x1B[1mcd\x1B[0me");
        let line = screen.line(screen.screen_start()).unwrap();
        let runs: Vec<_> = runs(line, 10).map(|(columns, style)| (columns, style.flags)).collect();
        assert_eq!(runs, [(0..2, Flags::empty()), (2..4, Flags::BOLD), (4..5, Flags::empty())]);
    }
}
