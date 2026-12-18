cask "previewplusplus" do
  version "1.3.1,5"
  sha256 "41f123d4c27418db81f72704023d3cb331fc532228fa0884b4686b8259722f9d"

  # GitHub hosts the v1.1.1 archive on the v1.1.0 release.
  release_version = version.csv.first
  build_number = version.csv.second
  release_tag = { "1.1.1" => "v1.1.0" }.fetch(release_version, "v#{release_version}")
  archive_version = build_number ? "#{release_version}-build#{build_number}" : release_version
  url "https://github.com/CptChangotra/PreviewPlusPlus/releases/download/#{release_tag}/PreviewPlusPlus-v#{archive_version}-macos.zip"
  name "Preview++"
  desc "Native Swift 6 PDF editor, Markdown/LaTeX workspace, EPUB & image viewer"
  homepage "https://github.com/CptChangotra/PreviewPlusPlus"

  depends_on macos: :tahoe

  app "Preview++.app"
  binary "#{appdir}/Preview++.app/Contents/MacOS/ppp"

  postflight_steps do
    # Clear Apple Gatekeeper quarantine attribute for ad-hoc signed community builds
    run "/usr/bin/xattr",
        args:         ["-dr", "com.apple.quarantine", "{{appdir}}/Preview++.app"],
        must_succeed: false
    run "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
        args:         ["-f", "{{appdir}}/Preview++.app"],
        must_succeed: false
    run "/System/Library/CoreServices/pbs",
        args:         ["-update"],
        must_succeed: false
  end

  uninstall quit: "com.previewplusplus.app"

  zap trash: [
    "~/Library/Application Support/Preview++",
    "~/Library/Preferences/com.previewplusplus.app.plist",
    "~/Library/Saved Application State/com.previewplusplus.app.savedState",
  ]

  caveats <<~EOS
    Preview++ is distributed unsigned (ad-hoc signed). Quarantine attributes were
    cleared automatically during installation so you can launch Preview++.app directly
    and use Finder → Services → "Open in Preview++" for PDF and Markdown files.
  EOS
end
