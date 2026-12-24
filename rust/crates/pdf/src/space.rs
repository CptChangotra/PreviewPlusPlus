//! Page space (what the reader sees, origin top left) to PDF user space and back.

use hayro::{
    hayro_interpret::util::TransformExt,
    hayro_syntax::page::Page,
    kurbo::{self, Affine},
};
use lopdf::Object;
use model::pdf::{PageSize, Point, Rect};

#[derive(Clone, Copy)]
pub struct PageSpace {
    size: PageSize,
    to_page: Affine,
    to_user: Affine,
}

impl PageSpace {
    pub fn of(page: &Page<'_>) -> Self {
        let (width, height) = page.render_dimensions();
        let to_page = page.initial_transform(true).to_kurbo();
        Self { size: PageSize { width: width.into(), height: height.into() }, to_page, to_user: to_page.inverse() }
    }

    pub fn size(&self) -> PageSize {
        self.size
    }

    pub fn point_to_page(&self, x: f64, y: f64) -> Point {
        let p = self.to_page * kurbo::Point::new(x, y);
        Point { x: p.x, y: p.y }
    }

    pub fn point_to_user(&self, p: Point) -> [f64; 2] {
        let p = self.to_user * kurbo::Point::new(p.x, p.y);
        [p.x, p.y]
    }

    pub fn rect_to_page(&self, [x0, y0, x1, y1]: [f64; 4]) -> Rect {
        Rect::spanning(self.point_to_page(x0, y0), self.point_to_page(x1, y1))
    }

    /// `[left, bottom, right, top]`, the order a PDF rectangle uses.
    pub fn rect_to_user(&self, rect: Rect) -> [f64; 4] {
        let [ax, ay] = self.point_to_user(Point { x: rect.x, y: rect.y });
        let [bx, by] = self.point_to_user(Point { x: rect.right(), y: rect.bottom() });
        [ax.min(bx), ay.min(by), ax.max(bx), ay.max(by)]
    }

    /// How far viewers turn the page, clockwise in degrees.
    pub fn turn(&self) -> f64 {
        let [a, b, ..] = self.to_page.as_coeffs();
        b.atan2(a).to_degrees().round().rem_euclid(360.0)
    }

    /// The operator that lets a content stream draw in page space, upright on rotated pages.
    pub fn drawing_matrix(&self) -> [f64; 6] {
        self.to_user.as_coeffs()
    }
}

/// A number without the noise that coordinate conversion leaves in the last digits.
pub fn real(value: f64) -> Object {
    Object::Real((value * 10_000.0).round() / 10_000.0)
}

pub fn reals(values: impl IntoIterator<Item = f64>) -> Object {
    Object::Array(values.into_iter().map(real).collect())
}
