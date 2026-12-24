//! Putting pictures on pages and changing them there (Swift: ImageObjectController.swift).

use super::super::{
    tools::Tool,
    viewer::{Cropping, Draft, Viewer},
};
use crate::browser::{self, choose_files, files_of};
use futures_util::future::join_all;
use leptos::{ev, prelude::*, task::spawn_local};
use model::pdf::{Annotation, AnnotationShape, PdfEdit, Placement, Point, Rect};
use uuid::Uuid;

/// The least and the most width of a picture that was chosen or dropped, in points.
const WIDTHS: (f64, f64) = (80.0, 220.0);
/// A signature fits in here.
const SIGNATURE: (f64, f64) = (180.0, 70.0);
/// How far pictures lie apart that were pasted together.
const OFFSET: f64 = 18.0;

/// A picture that has no place yet.
#[derive(Clone, Debug, PartialEq)]
pub struct LoosePicture {
    /// In base64.
    pub png: String,
    pub size: (f64, f64),
    /// The saved signature that it is.
    pub signature: Option<Uuid>,
}

impl LoosePicture {
    /// How large it becomes on the page.
    pub fn placed_size(&self) -> (f64, f64) {
        let (width, height) = (self.size.0.max(1.0), self.size.1.max(1.0));
        let scale = if self.signature.is_some() {
            (SIGNATURE.0 / width).min(SIGNATURE.1 / height)
        } else {
            width.clamp(WIDTHS.0, WIDTHS.1) / width
        };
        (width * scale, height * scale)
    }

    fn placed_at(self, center: Point) -> AnnotationShape {
        let (width, height) = self.placed_size();
        let rect = Rect { x: 0.0, y: 0.0, width, height }.centered_at(center);
        AnnotationShape::Picture { place: Placement::upright(rect), png: Some(self.png) }
    }
}

impl Viewer {
    /// Asks for a picture and holds it until the reader shows where it goes.
    pub(super) fn pick_picture(self) {
        choose_files("image/*", move |files| {
            spawn_local(async move {
                if let Some(picture) = self.read_pictures(files).await.into_iter().next() {
                    self.picture.set(Some(picture));
                    self.arm(Tool::Picture);
                }
            });
        });
    }

    /// Puts down the picture or signature in hand. The tool stays, for the next page.
    pub fn place_picture(self, page: usize, point: Point) {
        let Some(picture) = self.picture.get_untracked() else { return };
        let text = if picture.signature.is_some() {
            format!("Signed page {} (Esc to exit)", page + 1)
        } else {
            format!("Embedded image on page {}", page + 1)
        };
        self.add(Draft::new(page, self.color.get_untracked(), picture.placed_at(point)));
        self.app.tell(text);
    }

    /// Dropped pictures land where the pointer is.
    pub fn drop_files(self, event: &ev::DragEvent) {
        let files = files_of(event.data_transfer().and_then(|data| data.files()));
        let has_pictures = files.iter().any(|file| file.type_().starts_with("image/"));
        if !has_pictures {
            return;
        }
        event.prevent_default();
        event.stop_propagation();
        let (x, y) = self.position(event);
        let target = self.layout.with_untracked(|layout| layout.nearest(x, y));
        let Some((page, point)) = target.filter(|_| self.may_change()) else { return };
        spawn_local(async move {
            if let Some(picture) = self.read_pictures(files).await.into_iter().next() {
                self.add(Draft::new(page, self.color.get_untracked(), picture.placed_at(point)));
                self.app.tell(format!("Embedded image on page {}", page + 1));
            }
        });
    }

    /// Returns whether the clipboard has pictures.
    pub fn paste(self, event: &ev::ClipboardEvent) -> bool {
        let mut files = files_of(event.clipboard_data().and_then(|data| data.files()));
        files.retain(|file| file.type_().starts_with("image/"));
        if files.is_empty() {
            return false;
        }
        if self.document.is_locked() {
            self.app.fail("This PDF does not allow editing.");
            return true;
        }
        self.finish_editing(false);
        let Some((page, center)) = self.middle_of_view() else { return true };
        let Some(size) = untrack(|| self.document.page_size(page)) else { return true };
        spawn_local(async move {
            let pictures = self.read_pictures(files).await.into_iter().enumerate();
            let edits = pictures.map(|(index, picture)| {
                let by = index as f64 * OFFSET;
                let center = Point { x: center.x + by, y: center.y + by };
                let place = Placement::of_size(picture.size.0, picture.size.1, center, size);
                let shape = AnnotationShape::Picture { place, png: Some(picture.png) };
                Self::adding(Draft::new(page, self.color.get_untracked(), shape))
            });
            let edits: Vec<PdfEdit> = edits.collect();
            let last = edits.last().and_then(|edit| match edit {
                PdfEdit::AddAnnotation { id, .. } => Some(id.clone()),
                _ => None,
            });
            self.save_all(edits);
            self.selected.set(last.into_iter().collect());
        });
        true
    }

    async fn read_pictures(self, files: Vec<web_sys::File>) -> Vec<LoosePicture> {
        let read = join_all(files.iter().map(|file| browser::read_as_png(file))).await;
        let pictures: Vec<_> = read.into_iter().flatten().collect();
        if pictures.is_empty() && !files.is_empty() {
            self.app.fail("This image cannot be read.");
        }
        pictures.into_iter().map(|(png, size)| LoosePicture { png, size, signature: None }).collect()
    }

    /// The middle of what shows of the page that shows most.
    fn middle_of_view(self) -> Option<(usize, Point)> {
        let container = self.container.get_untracked()?;
        let (left, top) = (f64::from(container.scroll_left()), f64::from(container.scroll_top()));
        let (width, height) = (f64::from(container.client_width()), f64::from(container.client_height()));
        self.layout.with_untracked(|layout| {
            let visible = |page: &super::super::geometry::layout::Placed| {
                let (x, y) = (page.x.max(left), page.y.max(top));
                let (right, bottom) =
                    ((page.x + page.width).min(left + width), (page.y + page.height).min(top + height));
                let (width, height) = ((right - x).max(0.0), (bottom - y).max(0.0));
                (width * height, (x + width / 2.0, y + height / 2.0))
            };
            let most = layout.pages.iter().map(|page| (page.index, visible(page)));
            let (page, (_, (x, y))) = most.max_by(|(_, a), (_, b)| a.0.total_cmp(&b.0))?;
            Some((page, layout.point_on(page, x, y)))
        })
    }

    pub fn begin_crop(self, annotation: Annotation) {
        if let AnnotationShape::Picture { place, .. } = annotation.shape {
            self.select_only(annotation.id.clone());
            self.cropping.set(Some(Cropping { annotation, place }));
        }
    }

    /// Keeps what is visible now.
    pub fn finish_crop(self) {
        let Some(Cropping { annotation, place }) = self.cropping.try_update(Option::take).flatten() else { return };
        self.place_again(annotation, |_| place);
    }

    /// Returns whether a picture was being cropped.
    pub fn cancel_crop(self) -> bool {
        self.cropping.try_update(Option::take).flatten().is_some()
    }

    /// Saves another place for a picture.
    fn place_again(self, annotation: Annotation, change: impl FnOnce(Placement) -> Placement) {
        let AnnotationShape::Picture { place: before, .. } = annotation.shape else { return };
        let Some(size) = untrack(|| self.document.page_size(annotation.page)) else { return };
        let place = change(before).within(size);
        if place != before {
            let Annotation { id, page, color, .. } = annotation;
            let shape = AnnotationShape::Picture { place, png: None };
            self.document.edit(PdfEdit::UpdateAnnotation { id, page, color, shape });
        }
    }

    pub fn change_picture(self, change: PictureChange) {
        self.finish_crop();
        let Some(picture) = untrack(|| self.selected_picture()).filter(|_| !self.document.is_locked()) else { return };
        match change {
            PictureChange::Crop => self.begin_crop(picture),
            PictureChange::ResetCrop => self.place_again(picture, Placement::whole),
            PictureChange::TurnLeft => self.place_again(picture, |place| place.turned_to(place.turn - 90.0)),
            PictureChange::TurnRight => self.place_again(picture, |place| place.turned_to(place.turn + 90.0)),
            PictureChange::Delete => self.delete_selected(),
        }
    }
}

/// What the menu of a picture offers.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PictureChange {
    Crop,
    ResetCrop,
    TurnLeft,
    TurnRight,
    Delete,
}
