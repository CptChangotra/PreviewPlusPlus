use leptos::{html::ElementType, prelude::*};
use send_wrapper::SendWrapper;
use wasm_bindgen::{JsCast, closure::Closure};
use web_sys::{Element, ResizeObserver};

/// Calls `listener` whenever the cursor or the selection of the page changes, until the component is gone.
pub fn on_selection_change(listener: impl Fn() + 'static) {
    let listener = Closure::<dyn Fn()>::new(listener);
    let page = document();
    let _ = page.add_event_listener_with_callback("selectionchange", listener.as_ref().unchecked_ref());
    let listening = SendWrapper::new((page, listener));
    on_cleanup(move || {
        let (page, listener) = &*listening;
        let _ = page.remove_event_listener_with_callback("selectionchange", listener.as_ref().unchecked_ref());
    });
}

/// Hears of every key in the window before anything else does, until the component is gone.
pub fn on_first_key(listener: impl Fn(web_sys::KeyboardEvent) + 'static) {
    let listener = Closure::<dyn Fn(web_sys::KeyboardEvent)>::new(listener);
    let target = window();
    let _ = target.add_event_listener_with_callback_and_bool("keydown", listener.as_ref().unchecked_ref(), true);
    let listening = SendWrapper::new((target, listener));
    on_cleanup(move || {
        let (target, listener) = &*listening;
        let _ = target.remove_event_listener_with_callback_and_bool("keydown", listener.as_ref().unchecked_ref(), true);
    });
}

/// The inner size of an element, kept up to date. Hidden elements keep their last size.
pub fn use_size<E>(node: NodeRef<E>) -> Signal<(f64, f64)>
where
    E: ElementType,
    E::Output: JsCast + Clone + 'static,
{
    let size = RwSignal::new((0.0, 0.0));
    let observing = StoredValue::new_local(None::<(ResizeObserver, Closure<dyn Fn()>)>);
    Effect::new(move || {
        let Some(element) = node.get() else { return };
        let element: Element = element.unchecked_into();
        let measured = SendWrapper::new(element.clone());
        let measure = move || {
            let now = (f64::from(measured.client_width()), f64::from(measured.client_height()));
            if now.0 > 0.0 && size.get_untracked() != now {
                size.set(now);
            }
        };
        measure();
        let callback = Closure::<dyn Fn()>::new(measure);
        if let Ok(observer) = ResizeObserver::new(callback.as_ref().unchecked_ref()) {
            observer.observe(&element);
            observing.set_value(Some((observer, callback)));
        }
    });
    on_cleanup(move || {
        observing.try_update_value(|observing| {
            if let Some((observer, _)) = observing.take() {
                observer.disconnect();
            }
        });
    });
    size.into()
}
