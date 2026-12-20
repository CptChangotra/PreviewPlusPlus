import Foundation
import PreviewCore

extension WorkspaceSessionController {
    public func tag(for filePath: String) -> DocumentTag {
        let normalized = URL(fileURLWithPath: filePath).standardizedFileURL.path
        return tagsByPath[normalized] ?? .none
    }

    public func setTag(_ tag: DocumentTag, for url: URL) {
        let source = url.standardizedFileURL
        let previousTag = self.tag(for: source.path)
        let ext = source.pathExtension
        var stem = source.deletingPathExtension().lastPathComponent
        if previousTag != .none, stem.hasSuffix(" #" + previousTag.rawValue) {
            stem.removeLast(previousTag.rawValue.count + 2)
        }
        let name = stem + (tag == .none ? "" : " #" + tag.rawValue) + (ext.isEmpty ? "" : "." + ext)
        let normalized: String
        do {
            normalized = try coordinator.renameWorkspaceItem(source, to: name).path
        } catch {
            showStatus("Could not tag \(source.lastPathComponent). \(error.localizedDescription)", duration: 6)
            return
        }
        if tag == .none {
            tagsByPath.removeValue(forKey: normalized)
        } else {
            tagsByPath[normalized] = tag
        }
        coordinator.saveOrWarn("Could not save the tag for \(source.lastPathComponent).", in: self) {
            if let group = activeGroup {
                try coordinator.store.setGroupTag(tag, for: normalized, in: group.id)
            } else {
                try coordinator.store.setTag(tag, for: normalized, in: workspace.id)
            }
        }
        refreshFileTree()
    }

    public func setTagForActiveDocument(_ tag: DocumentTag) {
        guard let tab = activeTab else { return }
        let current = self.tag(for: tab.filePath)
        setTag(current == tag ? .none : tag, for: tab.fileURL)
    }
}
