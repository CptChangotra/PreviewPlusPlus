//! What the commands do.

mod note;
mod pdf;
mod window;

use super::Command;
use crate::{
    print,
    state::{App, OpenDocument},
};
use leptos::prelude::*;
use model::session::Zoom;

impl Command {
    pub fn run(self, app: App) {
        if self.run_in_window(app) {
            return;
        }
        match untrack(|| app.focused_document()) {
            Some(OpenDocument::Pdf(viewer)) => self.run_in_pdf(viewer),
            Some(OpenDocument::Note(editor)) => self.run_in_note(editor),
            Some(OpenDocument::Book(book)) => match self {
                Self::Find => book.find.open(),
                Self::FindNext => book.step_match(1),
                Self::FindPrevious => book.step_match(-1),
                Self::CopyWithSource => book.copy_with_source(),
                Self::Undo => book.undo(),
                Self::Redo => book.redo(),
                Self::Arm(tool) => book.choose_tool(tool),
                Self::DisarmTool => book.put_tool_away(),
                Self::ZoomIn => book.zoom_by(Some(Zoom::STEP)),
                Self::ZoomOut => book.zoom_by(Some(-Zoom::STEP)),
                Self::ActualSize | Self::FitWidth => book.zoom_by(None),
                Self::PreviousPage => book.step(-1),
                Self::NextPage => book.step(1),
                _ => {}
            },
            Some(OpenDocument::Picture(picture)) => match self {
                Self::Find => picture.find.open(),
                Self::FindNext => picture.step_match(1),
                Self::FindPrevious => picture.step_match(-1),
                Self::ZoomIn => picture.zoom_by(Zoom::STEP),
                Self::ZoomOut => picture.zoom_by(-Zoom::STEP),
                Self::ActualSize => picture.set_zoom(Zoom::Scale(1.0)),
                Self::FitWidth | Self::FitWidthAlias => picture.set_zoom(Zoom::FitWidth),
                Self::FitHeight | Self::FitHeightAlias => picture.set_zoom(Zoom::FitPage),
                Self::RotateLeft => picture.turn(-1),
                Self::RotateRight => picture.turn(1),
                Self::Print => print::print_picture(picture),
                _ => {}
            },
            None => {}
        }
    }
}
