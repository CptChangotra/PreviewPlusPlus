use crate::support::{TestApp, wanted};
use model::{
    document::DocumentKind,
    file::{FileNode, FileOperationResult},
    link::{LinkTarget, Mention},
    search::{SearchResults, SearchStage},
    workspace::{Workspace, WorkspaceKind},
};
use serde_json::json;

/// Two notes in the workspace, and a group with one of them.
async fn with_group() -> (TestApp, Workspace) {
    let app = TestApp::start().await;
    app.write("week 1/a.md", "See [[b]] and [picture](c.png).");
    app.write("week 1/c.png", "");
    app.write("b.md", "Eigenvalues");
    let new = json!({ "name": "Exam", "parent": app.workspace.id, "files": [app.absolute("week 1/a.md")] });
    let group = app.post("/api/groups", &new).await.json();
    (app, group)
}

async fn names(app: &TestApp, group: &Workspace) -> Vec<String> {
    let tree: Vec<FileNode> = app.get(&format!("/api/workspaces/{}/tree", group.id)).await.json();
    tree.into_iter().map(|node| node.path).collect()
}

#[tokio::test]
async fn a_group_lists_its_own_files() {
    let (app, group) = with_group().await;
    assert_eq!((group.kind, group.parent), (WorkspaceKind::Group, Some(app.workspace.id)));
    let (a, b) = (app.absolute("week 1/a.md"), app.absolute("b.md"));
    assert_eq!(names(&app, &group).await, [a.as_str()]);

    let listed = format!("/api/workspaces/{}/listed", group.id);
    app.put(&listed, &json!({ "files": [b, a] })).await.json::<Workspace>();
    assert_eq!(names(&app, &group).await, [a.as_str(), b.as_str()]);
    let found: SearchResults = app
        .post(
            &format!("/api/workspaces/{}/search", group.id),
            &wanted("eigenvalues", SearchStage::Texts(DocumentKind::Markdown)),
        )
        .await
        .json();
    assert_eq!(found.hits[0].path, b);

    app.delete(&listed, &json!({ "files": [a] })).await.json::<Workspace>();
    assert_eq!(names(&app, &group).await, [b.as_str()]);
    assert!(app.documents.join("week 1/a.md").exists(), "only the list is shorter");
}

#[tokio::test]
async fn notes_in_a_group_still_know_their_workspace() {
    let (app, group) = with_group().await;
    let (a, b) = (app.absolute("week 1/a.md"), app.absolute("b.md"));
    let leads_to = async |target: &str, wiki: bool| {
        let query = format!("resolve?target={target}&wiki={wiki}&from={}", a.replace(' ', "%20"));
        app.get(&format!("/api/workspaces/{}/{query}", group.id)).await.json::<LinkTarget>().path
    };
    assert_eq!(leads_to("b", true).await, Some(b.clone()));
    assert_eq!(leads_to("c.png", false).await, Some(app.absolute("week 1/c.png")));
    let mentions: Vec<Mention> = app.get(&format!("/api/workspaces/{}/backlinks?path={b}", group.id)).await.json();
    assert_eq!(mentions[0].path, a);
}

#[tokio::test]
async fn a_renamed_file_stays_in_its_groups() {
    let (app, group) = with_group().await;
    let rename = json!({ "op": "rename", "path": "week 1", "name": "week one" });
    app.post(&app.at("files"), &rename).await.json::<FileOperationResult>();
    let a = app.absolute("week one/a.md");
    assert_eq!(names(&app, &group).await, [a.as_str()]);

    // And the other way around: from the group.
    let rename = json!({ "op": "rename", "path": a, "name": "z.md" });
    let renamed = app.post(&format!("/api/workspaces/{}/files", group.id), &rename).await;
    assert_eq!(renamed.json::<FileOperationResult>().path, Some(app.absolute("week one/z.md")));
    assert_eq!(names(&app, &group).await, [app.absolute("week one/z.md")]);
}

#[tokio::test]
async fn groups_move_between_workspaces_and_go_with_them() {
    let (app, group) = with_group().await;
    let math: Workspace =
        app.post("/api/workspaces", &json!({ "root": app.documents.join("week 1"), "name": "Exam" })).await.json();
    assert_eq!(math.name, "Exam 2", "names say which one it is");
    let address = format!("/api/workspaces/{}", group.id);
    assert_eq!(app.patch(&address, &json!({ "parent": math.id })).await.json::<Workspace>().parent, Some(math.id));
    app.delete(&format!("/api/workspaces/{}", math.id), &()).await;
    let left: Vec<Workspace> = app.get("/api/workspaces").await.json();
    assert_eq!(left.iter().map(|w| w.id).collect::<Vec<_>>(), [app.workspace.id]);
}
