use crate::arguments::NewKind;
use library::Folder;
use model::pdf::PageStyle;

pub fn run(kind: NewKind, name: &str) -> anyhow::Result<()> {
    let folder = Folder::open(".")?;
    let path = match kind {
        NewKind::Md => library::create_file(&folder, "", name, "md", b"")?,
        NewKind::Pdf => library::create_file(&folder, "", name, "pdf", &pdf::create::blank(PageStyle::Blank)?)?,
    };
    println!("Created {}", folder.root().join(path).display());
    Ok(())
}
