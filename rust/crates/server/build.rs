//! Lets the server compile before the UI has been built.

fn main() {
    let folder = std::path::Path::new("../ui/dist");
    std::fs::create_dir_all(folder).expect("the UI folder can be created");
    println!("cargo:rerun-if-changed=../ui/dist");
}
