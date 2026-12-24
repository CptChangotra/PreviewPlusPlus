use markdown::{RenderStyle, Resolver};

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
}

fn html(text: &str) -> String {
    markdown::render(text, "here.md", &Workspace, Default::default()).html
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
    let note =
        markdown::render("$a<b$\n\n$$\nx\n$$\n\n```mermaid\nA-->B\n```", "here.md", &Workspace, Default::default());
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
    assert_contains(
        "![[slides.pdf#page=3&height=500]]",
        &["data-page=\"2\" data-height=\"500\"", "data-source=\"![[slides.pdf#page=3&amp;height=500]]\""],
    );
    assert_contains("![x](https://tracker.example/p.png)", &["not loaded"]);
}

#[test]
fn tasks_tags_headings_and_callouts() {
    assert_contains("text\n\n- [x] done", &["data-line=\"2\"", "checked"]);
    assert_contains("see #exam", &["data-tag=\"exam\""]);
    assert_contains("# Größe\n# Größe", &["id=\"größe\"", "id=\"größe-1\""]);
    assert_contains("```rust\nlet a;\n```", &["hl-keyword", "data-language=\"rust\""]);
}

#[test]
fn callouts_have_a_title_and_a_body() {
    let note = html("> [!info] Why **now**?\n> First\n>\n> Second\n\nafter");
    assert!(
        note.contains(
            "<div class=\"callout tone-note\"><div class=\"callout-title\"><span>Why <strong>now</strong>?</span>"
        ),
        "{note}"
    );
    assert!(note.contains("<div class=\"callout-body\">\n<p>First</p>\n<p>Second</p>\n</div></div>"), "{note}");
    assert_contains("> [!WARNING]\n> careful", &["tone-warning", "<span>Warning</span>", "<p>careful</p>"]);
    assert_contains(
        "> [!tip]- Closed\n> x",
        &["<details class=\"callout tone-tip\">", "<span>Closed</span></summary>"],
    );
    assert_contains("> [!tip]+\n> x", &["<details class=\"callout tone-tip\" open=\"\">", "<span>Tip</span>"]);
    assert_contains("> plain", &["<blockquote>"]);
    assert_contains(
        "> [!note] Only a title",
        &["<span>Only a title</span></div><div class=\"callout-body\"></div></div>"],
    );
}

#[test]
fn the_reader_decides_about_line_breaks_and_html() {
    assert_contains("one\ntwo", &["one<br>\ntwo"]);
    assert_contains("a <u>b</u>", &["<u>b</u>"]);
    let style = RenderStyle { strict_breaks: true, html: false, ..Default::default() };
    let html = |text| markdown::render(text, "here.md", &Workspace, style).html;
    assert!(html("one\ntwo").contains("one\ntwo"));
    assert!(html("a <u>b</u>\n\n<b>c</b>").contains("a &lt;u&gt;b&lt;/u&gt;"));
    assert!(!html("<b>c</b>").contains("<b>"));
    // What the app itself adds is not affected.
    assert!(html("- [x] done").contains("<input"));
}

#[test]
fn pictures_from_the_internet_have_to_be_allowed() {
    let style = RenderStyle { remote_images: true, ..Default::default() };
    let note = markdown::render("![x](https://example.org/p.png)", "here.md", &Workspace, style).html;
    assert!(note.contains("src=\"https://example.org/p.png\""));
}

#[test]
fn properties_and_marked_words_are_shown() {
    let note = html("---\ntitle: <b>\n---\na ==b **c**== `==d==`");
    assert!(
        note.contains("<details class=\"properties\">") && note.contains("<th>title</th><td>&lt;b&gt;</td>"),
        "{note}"
    );
    assert!(note.contains("a <mark>b <strong>c</strong></mark> <code>==d==</code>"), "{note}");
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

#[test]
fn links_are_listed_with_where_they_lead() {
    let note = "[[Other#Rings|the **rings**]] [site](https://example.org) [[missing]] ![[p.png]]";
    let links = markdown::render(note, "here.md", &Workspace, Default::default()).links;
    let labels = links.iter().map(|link| link.label.as_str()).collect::<Vec<_>>();
    assert_eq!(labels, ["the rings", "site", "missing"]);
    assert_eq!((links[0].path.as_deref(), links[0].anchor.as_deref()), (Some("notes/Other.md"), Some("rings")));
    assert!(links[1].is_external && links[2].path.is_none());
}
