use super::super::Command;
use crate::{
    pdf::{PictureChange, Viewer},
    print,
    state::Overlay,
};
use leptos::prelude::*;
use model::{
    document::DocumentKind,
    pdf::{PdfEdit, PdfExport},
    session::{PdfLayout, Zoom},
};
use std::sync::Arc;

impl Command {
    pub(super) fn run_in_pdf(self, viewer: Viewer) {
        let document = viewer.document;
        let page = untrack(|| viewer.page());
        let layout = |layout: PdfLayout| viewer.app.update_view(viewer.pane, |view| view.pdf_layout = layout);
        let current = viewer.view.with_untracked(|view| view.pdf_layout);
        match self {
            Self::Undo => viewer.undo(),
            Self::Redo => document.redo(),
            Self::Find => viewer.find.open(),
            Self::FindNext => viewer.step_match(1),
            Self::FindPrevious => viewer.step_match(-1),
            Self::DarkPages => {
                let is_dark = untrack(|| viewer.view.with(|view| viewer.app.has_dark_pages(view)));
                viewer.app.update_view(viewer.pane, |view| view.dark_pages = Some(!is_dark));
            }
            Self::ZoomIn => viewer.zoom_by(Zoom::STEP),
            Self::ZoomOut => viewer.zoom_by(-Zoom::STEP),
            Self::FitWidth | Self::FitWidthAlias => viewer.set_zoom(Zoom::FitWidth),
            Self::FitHeight | Self::FitHeightAlias => viewer.set_zoom(Zoom::FitPage),
            Self::ActualSize => viewer.set_zoom(Zoom::Scale(1.0)),
            Self::PreviousViewMode => layout(current.step(-1)),
            Self::NextViewMode => layout(current.step(1)),
            Self::ViewMode(wanted) => layout(wanted),
            Self::PreviousPage => viewer.step_page(-1),
            Self::NextPage => viewer.step_page(1),
            Self::RotateLeft => document.edit(PdfEdit::RotatePages { pages: vec![page], degrees: -90 }),
            Self::RotateRight => document.edit(PdfEdit::RotatePages { pages: vec![page], degrees: 90 }),
            Self::DeletePage => document.edit(PdfEdit::DeletePages { pages: vec![page] }),
            Self::DisarmTool => viewer.put_tool_away(),
            Self::CopyWithSource => viewer.copy_with_source(),
            Self::Arm(tool) => viewer.choose(tool),
            Self::ImportSignature => viewer.import_signature(),
            Self::RotatePictureLeft => viewer.change_picture(PictureChange::TurnLeft),
            Self::RotatePictureRight => viewer.change_picture(PictureChange::TurnRight),
            Self::ExportPdf => viewer.export(PdfExport::Copy),
            Self::ExportFlattened => viewer.export(PdfExport::Flattened),
            Self::ExportRedacted => viewer.export_redacted(),
            Self::ConvertToMarkdown => viewer.export(PdfExport::Markdown),
            Self::RecognizeText => viewer.recognize_text(),
            Self::AddPage(style) => document.edit(PdfEdit::InsertPage { at: page + 1, style }),
            Self::SlideInPages => {
                viewer.app.show_overlay(Overlay::SlideIn(Arc::new(move |(source, pages, is_next)| {
                    let (current, count) = untrack(|| (viewer.page(), document.page_count()));
                    let at = if is_next { (current + 1).min(count) } else { count };
                    document.edit(PdfEdit::ImportPages { source, at, pages });
                })))
            }
            Self::MergePdf => viewer.app.show_overlay(Overlay::PickFile {
                kind: DocumentKind::Pdf,
                chosen: Arc::new(move |source| {
                    let at = untrack(|| document.page_count());
                    document.edit(PdfEdit::ImportPages { source, at, pages: Vec::new() });
                }),
            }),
            Self::Print => print::print_pdf(viewer),
            _ => {}
        }
    }
}
