//! A forgiving walk through XML. Books are often slightly broken.

use quick_xml::{
    Reader,
    escape::unescape,
    events::{BytesStart, Event},
};

pub enum Node {
    Open { name: String, attributes: Vec<(String, String)> },
    Text(String),
    Close { name: String },
}

/// Names are in lower case and without their namespace prefix. Stops quietly at the first hopeless error.
pub fn walk(bytes: &[u8], mut visit: impl FnMut(Node)) {
    let text = String::from_utf8_lossy(bytes);
    let mut reader = Reader::from_str(text.trim_start_matches('\u{FEFF}'));
    let config = reader.config_mut();
    config.check_end_names = false;
    config.allow_unmatched_ends = true;
    config.allow_dangling_amp = true;
    loop {
        match reader.read_event() {
            Ok(Event::Start(tag)) => visit(open(&tag)),
            Ok(Event::Empty(tag)) => {
                visit(open(&tag));
                visit(Node::Close { name: local(tag.name().as_ref()) });
            }
            Ok(Event::End(tag)) => visit(Node::Close { name: local(tag.name().as_ref()) }),
            Ok(Event::Text(text)) => visit(Node::Text(decoded(&text))),
            Ok(Event::CData(text)) => visit(Node::Text(text.to_string())),
            Ok(Event::GeneralRef(name)) => visit(Node::Text(decoded(&format!("&{};", &*name)))),
            Ok(Event::Eof) | Err(_) => return,
            Ok(_) => {}
        }
    }
}

pub fn attribute<'a>(attributes: &'a [(String, String)], name: &str) -> Option<&'a str> {
    attributes.iter().find(|(key, _)| key == name).map(|(_, value)| value.trim())
}

fn open(tag: &BytesStart<'_>) -> Node {
    let attributes = tag
        .attributes()
        .with_checks(false)
        .flatten()
        .map(|attribute| (local(attribute.key.as_ref()), decoded(&attribute.value)))
        .collect();
    Node::Open { name: local(tag.name().as_ref()), attributes }
}

fn local(name: &str) -> String {
    let name = name.to_lowercase();
    name.rsplit(':').next().unwrap_or_default().to_owned()
}

/// Knows the five XML entities, numbers, and the few HTML ones that books rely on.
fn decoded(text: &str) -> String {
    let text = text
        .replace("&nbsp;", " ")
        .replace("&mdash;", "—")
        .replace("&ndash;", "–")
        .replace("&hellip;", "…")
        .replace("&shy;", "");
    unescape(&text).map_or_else(|_| text.clone(), |text| text.into_owned())
}
