cask "previewplusplus" do
  version "0.4.0"
  sha256 "7213c4a17ce4b33586b236fae11a5c32c2b25d3c6c17fab66a4b7c02eb8c8d22"

  url "https://github.com/CptChangotra/PreviewPlusPlus/releases/download/v#{version}/PreviewPlusPlus-v#{version}-macos.zip"
  name "Preview++"
  desc "Minimal, independent-first PDF editor, Markdown workspace, EPUB & image viewer"
  homepage "https://github.com/CptChangotra/PreviewPlusPlus"

  depends_on macos: :sequoia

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
