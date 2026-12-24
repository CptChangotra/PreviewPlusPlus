//! New files made from the document (Swift: +DocumentExport.swift, +PDFRedaction.swift, +PDFPages.swift).

use crate::{
    pdf::viewer::Viewer,
    state::{Overlay, Stake},
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    file::{file_name, join, parent_of},
    pdf::{ExportRequest, PdfExport},
};
use std::sync::Arc;

pub const WHAT_IS_LEFT: &str = "Every page in the redacted copy becomes an image. \
                                Selectable text, annotations, and original metadata are omitted.";

impl Viewer {
    /// Asks for a folder and a name first.
    pub fn export(self, export: PdfExport) {
        self.finish_editing(false);
        let path = self.document.path.get_untracked();
        let suggested = join(parent_of(&path), &export.name_for(&path));
        let text = matches!(export, PdfExport::Redacted(_)).then_some(WHAT_IS_LEFT);
        let chosen = Arc::new(move |(folder, name): (String, String)| {
            let export = export.clone();
            if join(&folder, &export.complete(&name)) == self.document.path.get_untracked() {
                self.app.tell(match export {
                    // Everything is in the file already.
                    PdfExport::Copy => format!("Saved {name}"),
                    PdfExport::Redacted(_) => "Choose a different file for the redacted copy.".into(),
                    _ => "Choose another file for the flattened copy.".into(),
                });
            } else {
                spawn_local(self.write_export(export, folder, name));
            }
        });
        self.app.show_overlay(Overlay::SaveAs { path: suggested, text, chosen });
    }

    async fn write_export(self, export: PdfExport, folder: String, name: String) {
        let _hold = self.app.hold(Stake::Work, "A new file is still being made from a PDF.");
        let is_redacted = matches!(export, PdfExport::Redacted(_));
        if is_redacted {
            self.is_redacting.set(true);
            self.app.tell("Exporting redacted PDF…");
        }
        let made = async {
            let (path, base) = self.document.settled().await?;
            let request = ExportRequest { base, folder, name, export: export.clone() };
            Some(self.document.project.export_pdf(&path, &request).await)
        };
        let result = made.await;
        if is_redacted {
            self.is_redacting.try_set(false);
        }
        match result {
            Some(Ok(made)) => {
                let path = made.path.unwrap_or_default();
                self.app.refresh_tree().await;
                match export {
                    PdfExport::Markdown => self.app.open(&path),
                    PdfExport::Pages(pages) => {
                        self.app.tell(format!("Extracted {} page(s) to {}", pages.len(), file_name(&path)));
                    }
                    _ => self.app.tell(format!("Exported {}", file_name(&path))),
                }
            }
            Some(Err(error)) => self.app.fail(match export {
                PdfExport::Markdown => format!("Could not export Markdown. {}", error.message),
                PdfExport::Redacted(_) => error.message,
                _ => format!("Export failed: {}", error.message),
            }),
            None => {}
        }
    }
}
