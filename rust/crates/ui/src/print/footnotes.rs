//! Addresses of links at the end of a printed note, where nobody can click
//! (Swift: `appendingURLFootnotes` in MarkdownPDFExporter.swift).

use super::dom::{all, make};
use web_sys::HtmlElement;

pub fn add_footnotes(content: &HtmlElement) {
    let mut addresses: Vec<String> = Vec::new();
    for link in all(content, "a[href]") {
        // Examples of code stay as they are.
        let is_code = link.closest("pre").ok().flatten().is_some();
        let Some(address) = link.get_attribute("href").filter(|address| !is_code && leads_out(address)) else {
            continue;
        };
        let number = addresses.iter().position(|known| *known == address).unwrap_or_else(|| {
            addresses.push(address);
            addresses.len() - 1
        });
        let mark = make("sup", "url-footnote-ref");
        mark.set_text_content(Some(&format!("[{}]", number + 1)));
        let _ = link.after_with_node_1(&mark);
    }
    if addresses.is_empty() {
        return;
    }
    let (section, title, list) = (make("section", "url-footnotes"), make("h2", ""), make("ol", ""));
    title.set_text_content(Some("Links"));
    for address in addresses {
        let (item, link) = (make("li", ""), make("a", ""));
        let _ = link.set_attribute("href", &address);
        link.set_text_content(Some(&address));
        let _ = item.append_child(&link);
        let _ = list.append_child(&item);
    }
    for part in [make("hr", ""), title, list] {
        let _ = section.append_child(&part);
    }
    let _ = content.append_child(&section);
}

pub fn leads_out(address: &str) -> bool {
    let address = address.to_lowercase();
    ["http://", "https://", "mailto:"].iter().any(|scheme| address.starts_with(scheme))
}
