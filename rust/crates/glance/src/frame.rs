//! What is around the content of every page.

use highlight::escaped;
use std::path::Path;

/// The look of the app. Only what a note needs.
const STYLES: [&str; 6] = [
    include_str!("../../ui/styles/00-theme.css"),
    include_str!("../../ui/styles/10-base.css"),
    include_str!("../../ui/styles/61-note-page.css"),
    include_str!("../../ui/styles/62-code-colors.css"),
    include_str!("../../ui/styles/63-callouts.css"),
    include_str!("assets/glance.css"),
];

pub struct Page<'a> {
    pub title: &'a str,
    pub is_dark: bool,
    pub body: String,
    /// The type, a name that others look it up by, and the code.
    pub scripts: Vec<(&'a str, &'a str, String)>,
}

impl Page<'_> {
    pub fn html(self) -> String {
        let nonce = nonce();
        let theme = if self.is_dark { "dark" } else { "light" };
        let mut html = format!(
            "<!DOCTYPE html>\n<html lang=\"en\" data-theme=\"{theme}\"><head><meta charset=\"utf-8\">\
             <meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; \
             style-src 'unsafe-inline'; font-src data:; frame-src data:; script-src 'nonce-{nonce}'\">\
             <title>{}</title><style>",
            escaped(self.title)
        );
        STYLES.iter().for_each(|style| html.push_str(style));
        html.push_str("</style></head>");
        html.push_str(&self.body);
        for (kind, name, code) in self.scripts {
            // The end of the element must not be in the code.
            let code = code.replace("</script", "<\\/script").replace("<!--", "<\\!--");
            html.push_str(&format!("<script type=\"{kind}\" data-path=\"{name}\" nonce=\"{nonce}\">{code}</script>"));
        }
        html.push_str("</html>\n");
        html
    }
}

/// Only scripts that are part of the page may run. Nobody who wrote a note can know their number.
fn nonce() -> String {
    use std::hash::{BuildHasher, RandomState};
    [(); 2].map(|()| format!("{:016x}", RandomState::new().hash_one("page"))).concat()
}

pub fn name_of(path: &Path) -> String {
    path.file_name().unwrap_or_default().to_string_lossy().into_owned()
}
