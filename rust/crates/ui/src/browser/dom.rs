use leptos::prelude::*;
use wasm_bindgen::JsCast;
use web_sys::{Element, EventTarget, HtmlElement};

/// Whether typing goes into a text field, so that single-key shortcuts must stay quiet.
pub fn is_editable(target: Option<EventTarget>) -> bool {
    let element = target.and_then(|target| target.dyn_into::<HtmlElement>().ok());
    element.is_some_and(|element| {
        matches!(element.tag_name().as_str(), "INPUT" | "TEXTAREA" | "SELECT") || element.is_content_editable()
    })
}

pub fn closest(target: Option<EventTarget>, selector: &str) -> Option<HtmlElement> {
    target?.dyn_into::<Element>().ok()?.closest(selector).ok()??.dyn_into().ok()
}

/// Gives something the focus without scrolling to it.
pub fn focus_in_place(element: &HtmlElement) {
    let still = web_sys::FocusOptions::new();
    still.set_prevent_scroll(true);
    let _ = element.focus_with_options(&still);
}

/// Gives the keyboard to something that was just made, then calls `ready`. That happens before the
/// next key is read: in Vim's normal mode, a letter that still went to the note could delete a line.
pub fn take_keyboard(element: HtmlElement, ready: impl Fn(&HtmlElement) + 'static) {
    let take = move || {
        if focused_element().as_ref() != Some(&element) {
            let _ = element.focus();
            ready(&element);
        }
    };
    take();
    // It may not be on the page yet, or whatever closes right now gives the keyboard back.
    request_animation_frame(take);
}

/// What is selected on the page itself, outside of text fields.
pub fn selected_text() -> Option<String> {
    let text = window().get_selection().ok()??.to_string().as_string()?;
    (!text.trim().is_empty()).then_some(text)
}

/// Opens an address outside the app.
pub fn open_externally(address: &str) {
    let _ = window().open_with_url_and_target_and_features(address, "_blank", "noopener");
}

/// Lets the browser download from `address` without leaving the page.
pub fn download(address: &str) {
    let Ok(link) = document().create_element("a").map(|link| link.unchecked_into::<web_sys::HtmlAnchorElement>())
    else {
        return;
    };
    link.set_href(address);
    link.set_download("");
    link.click();
}

/// Takes the focus from whatever is being written, which makes it save.
pub fn leave_field() {
    if let Some(field) = document().active_element().and_then(|field| field.dyn_into::<HtmlElement>().ok()) {
        let _ = field.blur();
    }
}

/// Gives a drag something to carry, without which some browsers do not start it. The text
/// ends up in a note when it is dropped there.
pub fn carry(event: &web_sys::DragEvent, text: &str) {
    if let Some(data) = event.data_transfer() {
        let _ = data.set_data("text/plain", text);
    }
}

/// Everything the pointer does until it is released goes to the element that hears of this event.
pub fn capture_pointer(event: &web_sys::PointerEvent) {
    if let Some(element) = event.current_target().and_then(|target| target.dyn_into::<Element>().ok()) {
        let _ = element.set_pointer_capture(event.pointer_id());
    }
}

/// What has the keyboard.
pub fn focused_element() -> Option<HtmlElement> {
    document().active_element()?.dyn_into().ok()
}

/// What the styles say about an element.
pub fn style_value(element: &Element, name: &str) -> String {
    let style = window().get_computed_style(element).ok().flatten();
    style.and_then(|style| style.get_property_value(name).ok()).unwrap_or_default()
}

pub fn font_family(element: &Element) -> String {
    style_value(element, "font-family")
}

pub fn pixel_ratio() -> f64 {
    window().device_pixel_ratio().max(1.0)
}

/// Whether the islands lie on top of the document, as on a phone. `20-window.css` has the same limit.
pub fn is_narrow() -> bool {
    window().match_media("(width < 760px)").ok().flatten().is_some_and(|query| query.matches())
}

/// Follows the system's light or dark preference.
pub fn prefers_dark() -> Signal<bool> {
    prefers("(prefers-color-scheme: dark)")
}

/// Whether somebody needs clearer lines.
pub fn prefers_contrast() -> Signal<bool> {
    prefers("(prefers-contrast: more)")
}

/// Whether a media query holds.
pub(super) fn prefers(what: &str) -> Signal<bool> {
    let query = window().match_media(what).ok().flatten();
    let is_wanted = RwSignal::new(query.as_ref().is_some_and(web_sys::MediaQueryList::matches));
    if let Some(query) = query {
        let list = query.clone();
        let changed = wasm_bindgen::closure::Closure::<dyn Fn()>::new(move || is_wanted.set(list.matches()));
        let _ = query.add_event_listener_with_callback("change", changed.as_ref().unchecked_ref());
        // The preference is watched for as long as the page lives.
        changed.forget();
    }
    is_wanted.into()
}

/// The elements directly inside of one.
pub fn children(element: &web_sys::Element) -> Vec<web_sys::Element> {
    let children = element.children();
    (0..children.length()).filter_map(|index| children.item(index)).collect()
}

/// Below the lower left corner of what was clicked, where a menu or popover belongs.
pub fn below(event: &web_sys::MouseEvent) -> Option<(f64, f64)> {
    let target = event.current_target()?.dyn_into::<web_sys::Element>().ok()?;
    let bounds = target.get_bounding_client_rect();
    Some((bounds.left(), bounds.bottom() + 5.0))
}

/// Where something opens that belongs above a button.
pub fn above(event: &web_sys::MouseEvent) -> Option<(f64, f64)> {
    let target = event.current_target()?.dyn_into::<web_sys::Element>().ok()?;
    let bounds = target.get_bounding_client_rect();
    Some((bounds.left(), bounds.top() - 8.0))
}

/// Where the pointer is.
pub fn pointer(event: &web_sys::MouseEvent) -> (f64, f64) {
    (f64::from(event.client_x()), f64::from(event.client_y()))
}

/// Asks the user for files of their computer, then runs `chosen` with them.
pub fn choose_files(accept: &str, chosen: impl FnOnce(Vec<web_sys::File>) + 'static) {
    let Some(field) =
        document().create_element("input").ok().and_then(|field| field.dyn_into::<web_sys::HtmlInputElement>().ok())
    else {
        return;
    };
    field.set_type("file");
    field.set_multiple(true);
    field.set_accept(accept);
    let source = field.clone();
    let done = wasm_bindgen::closure::Closure::once_into_js(move || chosen(files_of(source.files())));
    let _ = field.add_event_listener_with_callback("change", done.unchecked_ref());
    field.click();
}

pub fn files_of(files: Option<web_sys::FileList>) -> Vec<web_sys::File> {
    files.map(|files| (0..files.length()).filter_map(|index| files.get(index)).collect()).unwrap_or_default()
}

/// Tells this window about a key that was pressed on a page inside of it. Returns whether that page
/// should still do with it what it always does.
pub fn repeat_key(event: &web_sys::KeyboardEvent) -> bool {
    let options = web_sys::KeyboardEventInit::new();
    options.set_key(&event.key());
    options.set_code(&event.code());
    options.set_ctrl_key(event.ctrl_key());
    options.set_alt_key(event.alt_key());
    options.set_shift_key(event.shift_key());
    options.set_meta_key(event.meta_key());
    options.set_repeat(event.repeat());
    options.set_cancelable(true);
    let copy = web_sys::KeyboardEvent::new_with_keyboard_event_init_dict(&event.type_(), &options);
    copy.ok().and_then(|copy| window().dispatch_event(&copy).ok()).unwrap_or(true)
}
