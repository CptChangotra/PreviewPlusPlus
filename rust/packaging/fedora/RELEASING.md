# Publishing a version

Installed apps look at the releases of `M-Akram-H/PreviewPlusPlus` on GitHub once a day. They find a
version only if the names below are exactly right.

## 1. Raise the version

The number has three parts, such as `0.3.0`, and stands in five places:

- `version` in `rust/Cargo.toml`
- `rust/Cargo.lock`, which `cargo check` updates
- `Version` in `rust/packaging/fedora/previewplusplus.spec`
- a new entry at the top of `%changelog` in the same file
- the link under “Fedora 45” in the `README.md` of the whole project

## 2. Test and build, in `rust/`

```bash
cargo test --locked
```

```bash
docker build --file packaging/fedora/Dockerfile --output packages .
```

Install the package once and open a document before anybody else does.

## 3. Publish

Commit and push, then create the release from `rust/packages`. For version 0.3.0:

```bash
sha256sum previewplusplus-0.3.0-1.fc45.x86_64.rpm > SHA256SUMS
```

```bash
gh release create fedora-v0.3.0 previewplusplus-0.3.0-1.fc45.x86_64.rpm SHA256SUMS --repo M-Akram-H/PreviewPlusPlus --title "Preview++ 0.3.0 for Fedora 45" --notes "What is new"
```

| What | Exactly | Otherwise |
| :--- | :--- | :--- |
| Tag | `fedora-vX.Y.Z` | the release is not seen. Tags like `v1.2.0` belong to the macOS app |
| Package | `previewplusplus-X.Y.Z-N.fcNN.x86_64.rpm`, as the build names it | the app offers only the download page |

- **Pre-releases** are offered like all others. Mark them on GitHub, not in the tag: `fedora-v0.3.0-rc1`
  is not seen.
- **Drafts** are not seen, so a release can be prepared in peace.
- **Another Fedora:** add its package to the same release. Everyone gets the one for their system, or
  else the newest one for an earlier Fedora.
- **The checksum** the app compares with is calculated by GitHub. `SHA256SUMS` is for people.
- **A broken version** is best followed by a higher one. Deleting it only helps those who do not have
  it yet, because the app never goes back.

## 4. Look

`cargo test -p update --test live -- --ignored` asks the real GitHub whether the newest release has a package and checksums, and downloads one file.

## What signing would add

Today the app trusts GitHub: whoever can publish there can reach every installed app. A signature
with a key that is not on GitHub would close that gap. It is not set up.
