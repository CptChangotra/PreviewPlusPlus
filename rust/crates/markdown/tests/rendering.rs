use markdown::Resolver;

struct Workspace;

impl Resolver for Workspace {
    fn resolve(&self, target: &str, _: bool) -> Option<String> {
        match target {
            "Other" => Some("notes/Other.md".into()),
            "missing" => None,
            path => Some(path.to_owned()),
        }
    }
    fn file_url(&self, path: &str) -> String {
        format!("/file?path={path}")
    }
    fn pdf_page_url(&self, path: &str, page: usize) -> String {
        format!("/pdf?path={path}&page={page}")
    }
    fn allows_remote_images(&self) -> bool {
        false
    }
}

fn html(text: &str) -> String {
    markdown::render(text, "here.md", &Workspace).html
}

fn assert_contains(text: &str, expected: &[&str]) {
    let html = html(text);
    for part in expected {
        assert!(html.contains(part), "{part:?} is missing from\n{html}");
    }
}

#[test]
fn links_know_where_they_lead() {
    assert_contains(
        "[[Other#My Part|there]]",
        &["data-path=\"notes/Other.md\"", "data-anchor=\"my-part\"", ">there</a>"],
    );
    assert_contains("[[slides.pdf#page=4]]", &["data-anchor=\"page=4\""]);
    assert_contains("[up](#my-part)", &["data-path=\"here.md\"", "data-anchor=\"my-part\""]);
    assert_contains("[[missing]]", &["class=\"missing\"", "data-target=\"missing\""]);
    assert_contains("[web](https://example.org)", &["class=\"external\"", "rel=\"noopener noreferrer\""]);
}

#[test]
fn math_and_diagrams_are_left_for_the_page() {
    let note = markdown::render("$a<b$\n\n$$\nx\n$$\n\n```mermaid\nA-->B\n```", "here.md", &Workspace);
    assert!(note.has_math && note.has_diagrams);
    assert!(note.html.contains("<span class=\"math-inline\">a&lt;b</span>"), "{}", note.html);
    assert!(note.html.contains("class=\"math-display\""));
    assert!(note.html.contains("<pre class=\"diagram\">A--&gt;B"));
}

#[test]
fn files_can_be_embedded() {
    assert_contains("![[pic.png|300]]", &["src=\"/file?path=pic.png\"", "width=\"300\""]);
    assert_contains("![A cat](cat.png)", &["alt=\"A cat\""]);
    assert_contains("![[slides.pdf#page=3]]", &["src=\"/pdf?path=slides.pdf&amp;page=2\"", "data-anchor=\"page=3\""]);
    assert_contains("![x](https://tracker.example/p.png)", &["not loaded"]);
}

#[test]
fn tasks_tags_headings_and_callouts() {
    assert_contains("text\n\n- [x] done", &["data-line=\"2\"", "checked"]);
    assert_contains("see #exam", &["data-tag=\"exam\""]);
    assert_contains("# Größe\n# Größe", &["id=\"größe\"", "id=\"größe-1\""]);
    assert_contains("> [!WARNING]\n> careful", &["markdown-alert-warning"]);
    assert_contains("```rust\nlet a;\n```", &["hl-keyword", "data-language=\"rust\""]);
}

#[test]
fn front_matter_is_not_shown() {
    assert!(!html("---\nsecret: 1\n---\nbody").contains("secret"));
}

#[test]
fn hostile_html_is_defused() {
    let note = "<script>alert(1)</script><img src=x onerror=alert(1)><a href=\"javascript:alert(1)\">x</a>\n\n\
                <iframe src=//evil></iframe><a href=\"data:text/html,<script>\">y</a><input type=text>\n\n\
                [[\"><script>alert(2)</script>]] ```\"><script>x\n```";
    let html = html(note);
    for bad in ["<script", "onerror", "javascript:", "<iframe", "data:text", "type=\"text\""] {
        assert!(!html.contains(bad), "{bad} survived in\n{html}");
    }
}
