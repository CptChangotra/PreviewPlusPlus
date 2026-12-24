//! Lets the server compile before the UI has been built.

fn main() {
    let folder = std::path::Path::new("../ui/dist");
    std::fs::create_dir_all(folder).expect("the UI folder can be created");
    // A development build reads the UI while it runs, so a new UI does not make it outdated.
    let is_built_in = std::env::var("PROFILE").is_ok_and(|profile| profile == "release");
    println!("cargo:rerun-if-changed={}", if is_built_in { "../ui/dist" } else { "build.rs" });
}
