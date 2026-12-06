cask "previewplusplus" do
  version "1.0.0"
  sha256 "1cd36da53e11ff71fbb0c759d036d50647480f4da2c73fd0e09859ceb7280077"

  url "https://github.com/CptChangotra/PreviewPlusPlus/releases/download/v#{version}/PreviewPlusPlus-v#{version}-macos.zip"
  name "Preview++"
  desc "Native Swift 6 PDF editor, Markdown/LaTeX workspace, EPUB & image viewer"
  homepage "https://github.com/CptChangotra/PreviewPlusPlus"

  depends_on macos: ">= :tahoe"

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
