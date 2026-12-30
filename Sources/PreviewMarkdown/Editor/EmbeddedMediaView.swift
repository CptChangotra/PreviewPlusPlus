import AppKit
import AVKit
import PreviewCore

/// Plays a sound or video file inside a note.
final class EmbeddedMediaView: NSView {
    private let playerView = AVPlayerView()
    private(set) var url: URL?

    static func height(of kind: MarkdownFileEmbed.Kind, width: CGFloat) -> CGFloat {
        kind == .audio ? 48 : (min(width, 640) * 9 / 16).rounded()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        playerView.controlsStyle = .inline
        playerView.autoresizingMask = [.width, .height]
        playerView.frame = bounds
        addSubview(playerView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isPlaying: Bool { (playerView.player?.rate ?? 0) != 0 }

    func show(_ file: URL) {
        guard url != file else { return }
        url = file
        playerView.player?.pause()
        playerView.player = AVPlayer(url: file)
        setAccessibilityLabel(file.lastPathComponent)
    }

    func stop() {
        playerView.player?.pause()
        playerView.player = nil
        url = nil
        removeFromSuperview()
    }
}

extension MarkdownEditorView.Coordinator {
    /// The sound and video files this note plays, without those whose source is being edited.
    func shownMedia(in view: NSTextView) -> [(embed: MarkdownFileEmbed, url: URL)] {
        fileEmbeds.compactMap { embed in
            guard embed.kind != .note, !isFolded(embed.range), !isEditing(embed.range, in: view),
                  let url = mediaFile(embed) else { return nil }
            return (embed, url)
        }
    }

    private func mediaFile(_ embed: MarkdownFileEmbed) -> URL? {
        var file = parent.resolveLinkMeta?(embed.target, embed.isWikilink).url
        if file == nil, !embed.isWikilink, !parent.isInsideWorkspace, let base = parent.noteBaseDirectory {
            file = base.appendingPathComponent(WorkspaceLinkParser.splitMarkdownDestination(embed.target).pathPart).standardizedFileURL
        }
        return file.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    func layoutMediaBlocks() {
        guard let view = textView, let layout = view.layoutManager, let container = view.textContainer else { return }
        let media = shownMedia(in: view)
        let text = view.string as NSString, origin = view.textContainerOrigin
        let band = view.visibleRect.insetBy(dx: 0, dy: -view.visibleRect.height)
        var kept = Set<Int>(), offsets: [Int: CGFloat] = [:]
        for (index, item) in media.enumerated() where item.embed.range.upperBound <= text.length {
            let paragraph = text.paragraphRange(for: item.embed.range)
            let glyphs = layout.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
            guard glyphs.length > 0 else { continue }
            let line = layout.lineFragmentUsedRect(forGlyphAt: glyphs.upperBound - 1, effectiveRange: nil)
            let offset = offsets[paragraph.location] ?? heightOfPicturesAndPDFs(below: paragraph, in: view) + 4
            let height = EmbeddedMediaView.height(of: item.embed.kind, width: container.size.width)
            offsets[paragraph.location] = offset + height + 10
            let frame = CGRect(x: origin.x, y: origin.y + line.maxY + offset, width: min(container.size.width, 640), height: height)
            // Sound goes on while the note is scrolled.
            guard frame.intersects(band) || mediaBlocks[index]?.isPlaying == true else { continue }
            kept.insert(index)
            let block = mediaBlocks[index] ?? EmbeddedMediaView(frame: frame)
            if mediaBlocks[index] == nil {
                mediaBlocks[index] = block
                view.addSubview(block)
            }
            if block.frame != frame { block.frame = frame }
            block.show(item.url)
        }
        for index in mediaBlocks.keys.filter({ !kept.contains($0) }) { mediaBlocks.removeValue(forKey: index)?.stop() }
    }

    func removeMediaBlocks() {
        for block in mediaBlocks.values { block.stop() }
        mediaBlocks.removeAll()
    }
}
