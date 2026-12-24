//! Prints what the page has prepared for the printer.
//!
//! WebKit lets a page print only once it has nothing left to load, and this one always listens to
//! its server. So the page asks its window, which also knows the size of the paper.

use serde::Deserialize;
use tao::window::Window;
use wry::WebView;

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Order {
    /// The width and height of a sheet in points. Without them, the printer's own paper is used.
    pub paper: Option<(f64, f64)>,
    /// What a file is called that is printed instead of paper.
    pub title: String,
}

/// Shows the system's print dialog. `done` hears when the page may clear away.
#[cfg(target_os = "linux")]
pub fn print(page: &WebView, window: &Window, order: &Order, done: impl Fn() + Clone + 'static) {
    use tao::platform::unix::WindowExtUnix;
    use webkit2gtk::{PrintOperation, PrintOperationExt, PrintOperationResponse};
    use wry::WebViewExtUnix;

    let printing = PrintOperation::new(&page.webview());
    let settings = gtk::PrintSettings::new();
    settings.set(gtk::PRINT_SETTINGS_OUTPUT_BASENAME, Some(&order.title));
    if let Some(setup) = order.paper.map(sheet) {
        settings.set_paper_size(&setup.paper_size());
        settings.set_orientation(setup.orientation());
        printing.set_page_setup(&setup);
    }
    printing.set_print_settings(&settings);
    let finished = done.clone();
    printing.connect_finished(move |_| finished());
    let window = window.gtk_window().clone();
    // The dialog waits for the user, and the rest of the app must not wait with it.
    gtk::glib::idle_add_local_once(move || {
        if printing.run_dialog(Some(&window)) != PrintOperationResponse::Print {
            done();
        }
    });
}

/// Paper without margins, which are part of the pages.
#[cfg(target_os = "linux")]
fn sheet((width, height): (f64, f64)) -> gtk::PageSetup {
    use gtk::{PageOrientation, PageSetup, PaperSize, Unit};

    // Printers know these by name.
    const KNOWN: [(&str, f64, f64); 3] =
        [("na_letter", 612.0, 792.0), ("iso_a4", 595.0, 842.0), ("na_legal", 612.0, 1008.0)];
    let (short, long) = (width.min(height), width.max(height));
    let is_close = |(_, w, h): &&(&str, f64, f64)| (w - short).abs() < 2.0 && (h - long).abs() < 2.0;
    let paper = match KNOWN.iter().find(is_close) {
        Some((name, ..)) => PaperSize::new(Some(name)),
        None => PaperSize::new_custom("page", "Page", short, long, Unit::Points),
    };
    let setup = PageSetup::new();
    setup.set_paper_size(&paper);
    setup.set_orientation(if width > height { PageOrientation::Landscape } else { PageOrientation::Portrait });
    setup.set_top_margin(0.0, Unit::Points);
    setup.set_bottom_margin(0.0, Unit::Points);
    setup.set_left_margin(0.0, Unit::Points);
    setup.set_right_margin(0.0, Unit::Points);
    setup
}

#[cfg(not(target_os = "linux"))]
pub fn print(page: &WebView, _: &Window, _: &Order, done: impl Fn() + Clone + 'static) {
    let _ = page.print();
    done();
}
