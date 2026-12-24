Name:           previewplusplus
Version:        0.3.3
Release:        1%{?dist}
Summary:        Read and annotate PDFs, and write linked notes next to them
# Ours first, then those of the libraries. Their texts are in THIRD-PARTY-LICENSES.txt.
License:        GPL-3.0-or-later AND Apache-2.0 AND BSD-3-Clause AND BSL-1.0 AND CC0-1.0 AND ISC AND MIT AND MPL-2.0 AND Unicode-3.0 AND Zlib
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  cargo
BuildRequires:  desktop-file-utils
BuildRequires:  gcc
BuildRequires:  pkgconfig(webkit2gtk-4.1)
BuildRequires:  rust >= 1.92
BuildRequires:  rust-std-static-wasm32-unknown-unknown

# Reads scanned pages. The app works without it.
Recommends:     tesseract
Recommends:     tesseract-langpack-eng
# Reads HEIC pictures. Those of phones also need libheif-freeworld from RPM Fusion.
Recommends:     libheif-tools
# Asks for the password when the app updates itself.
Recommends:     polkit

# Cargo strips the programs already, so there is nothing to put into a debug package.
%global debug_package %{nil}

%description
Preview++ opens a folder of PDFs, Markdown notes, EPUB books and pictures as one workspace.
It highlights and annotates PDFs, writes notes with maths and diagrams, links documents with
each other and finds text in all of them. Everything stays on your computer.

%prep
%autosetup

%build
# RPM's own flags are for programs. The linker for WebAssembly refuses them.
env --unset=RUSTFLAGS cargo xtask ui
cargo build --release --locked --package cli --package desktop
cargo xtask licenses > THIRD-PARTY-LICENSES.txt

%install
built="${CARGO_TARGET_DIR:-target}/release"
install -Dpm 0755 "$built/ppp" %{buildroot}%{_bindir}/ppp
install -Dpm 0755 "$built/previewplusplus" %{buildroot}%{_bindir}/previewplusplus
install -Dpm 0644 packaging/fedora/com.previewplusplus.app.desktop %{buildroot}%{_datadir}/applications/com.previewplusplus.app.desktop
install -Dpm 0644 crates/ui/public/icon.png %{buildroot}%{_datadir}/icons/hicolor/512x512/apps/previewplusplus.png

# The space bar in GNOME Files shows notes and books. Sushi looks here on every architecture.
install -Dpm 0644 packaging/sushi/previewplusplus.js %{buildroot}%{_prefix}/lib/sushi/plugins-1/previewplusplus.js

install -d %{buildroot}%{_datadir}/zsh/site-functions
"$built/ppp" --zsh-completion > %{buildroot}%{_datadir}/zsh/site-functions/_ppp

%check
desktop-file-validate %{buildroot}%{_datadir}/applications/com.previewplusplus.app.desktop

%files
%license LICENSE NOTICE.txt THIRD-PARTY-LICENSES.txt
%{_bindir}/ppp
%{_bindir}/previewplusplus
%{_datadir}/applications/com.previewplusplus.app.desktop
%{_datadir}/icons/hicolor/512x512/apps/previewplusplus.png
%{_datadir}/zsh/site-functions/_ppp
%dir %{_prefix}/lib/sushi
%dir %{_prefix}/lib/sushi/plugins-1
%{_prefix}/lib/sushi/plugins-1/previewplusplus.js

%changelog
* Thu Dec 24 2026 Preview++ contributors - 0.3.3-1
- Pauses the download of an update, and waits for the internet when it is gone
- Opens new windows in Solo without the countdown, if wanted
- Leaves no dots behind in menus

* Thu Dec 24 2026 Preview++ contributors - 0.3.2-1
- Moves the window every time, not only the first
- Has the window buttons of Fedora, and maximizes instead of filling the screen

* Thu Dec 24 2026 Preview++ contributors - 0.3.1-1
- Shows a document sooner after the start
- Opens a submenu a second time without crashing

* Thu Dec 24 2026 Preview++ contributors - 0.3.0-1
- Looks and works like the macOS app, part by part
- Finds, downloads and installs newer versions by itself

* Tue Dec 22 2026 Preview++ contributors - 0.2.0-1
- Library of symbols, suggestions and checks for LaTeX formulas in notes

* Tue Dec 22 2026 Preview++ contributors - 0.1.0-1
- First version
