//! Says so when the interface has crashed. WebAssembly cannot continue after that.

use wasm_bindgen::JsCast;

/// Everything is saved as it is typed, so starting again loses next to nothing.
const MESSAGE: &str = "The interface has crashed. Your documents are saved.";

pub fn report_crashes() {
    std::panic::set_hook(Box::new(|panic| {
        console_error_panic_hook::hook(panic);
        // There is no way to report that this failed as well.
        let _ = show_message();
    }));
}

/// Uses nothing but the browser, because the app's own state may be broken.
fn show_message() -> Option<()> {
    const ID: &str = "crashed";
    let document = web_sys::window()?.document()?;
    if document.get_element_by_id(ID).is_some() {
        return Some(());
    }
    let message = document.create_element("a").ok()?.unchecked_into::<web_sys::HtmlElement>();
    message.set_id(ID);
    message.set_attribute("role", "alert").ok()?;
    message.set_attribute("href", "/").ok()?;
    message.set_text_content(Some(&format!("{MESSAGE} Click here to start it again.")));
    document.body()?.append_child(&message).ok()?;
    Some(())
}
