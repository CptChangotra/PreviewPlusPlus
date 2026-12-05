cask "previewplusplus" do
  version "0.2.1"
  sha256 "f92bd9d172ff2076cd86e04c44180f0a5a7a79c9e728e099ad66dea2d9836de0"

  url "https://github.com/CptChangotra/PreviewPlusPlus/releases/download/v#{version}/PreviewPlusPlus-v#{version}-macos.zip"
  name "Preview++"
  desc "Minimal, independent-first macOS PDF editor, Markdown workspace, EPUB & image viewer"
  homepage "https://github.com/CptChangotra/PreviewPlusPlus"

  depends_on macos: ">= :sequoia"

  app "Preview++.app"
  binary "#{appdir}/Preview++.app/Contents/MacOS/ppp"

  postflight do
    # Clear Apple Gatekeeper quarantine attribute for ad-hoc signed community builds
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/Preview++.app"],
                   must_succeed: false
    system_command "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                   args: ["-f", "#{appdir}/Preview++.app"],
                   must_succeed: false
    system_command "/System/Library/CoreServices/pbs",
                   args: ["-update"],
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
