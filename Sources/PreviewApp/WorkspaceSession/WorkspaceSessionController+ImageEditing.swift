import AppKit
import PreviewCore
import PreviewImage

extension WorkspaceSessionController {
    var canEditActiveImage: Bool {
        guard let tab = activeTab, tab.kind == .image else { return false }
        return !requiresSaveAs(for: tab.id) && tab.fileURL.pathExtension.lowercased() != "svg"
    }

    /// Whether the picture is shown turned from how its file has it.
    func isImageTurned(_ tabID: UUID) -> Bool { imageQuarterTurns(tabID) != 0 }

    private func imageQuarterTurns(_ tabID: UUID) -> Int {
        let turns = Int((imageRotations[tabID, default: 0] / 90).rounded()) % 4
        return turns < 0 ? turns + 4 : turns
    }

    func toggleImageCropping() {
        guard let tab = activeTab, canEditActiveImage else { return }
        if croppingImageTabID == tab.id {
            croppingImageTabID = nil
        } else {
            croppingImageTabID = tab.id
            updateTabZoomMode(.fitPage, for: tab.id) // The whole picture has to be in view to drag across it.
        }
    }

    func saveImageRotation() {
        guard let tab = activeTab, canEditActiveImage, isImageTurned(tab.id) else { return }
        Task { await editImage(tab.id, crop: nil) }
    }

    /// Writes the picture as it is shown, turned and cut to `crop`. Undo brings the old file back.
    func editImage(_ tabID: UUID, crop: CGRect?) async {
        guard !editingImageTabIDs.contains(tabID), let tab = tabs.first(where: { $0.id == tabID }) else { return }
        croppingImageTabID = nil
        editingImageTabIDs.insert(tabID)
        defer { editingImageTabIDs.remove(tabID) }
        let url = tab.fileURL, turns = imageQuarterTurns(tabID), rotation = imageRotations[tabID, default: 0]
        do {
            let (version, edited, keepsFormat) = try await Task.detached(priority: .userInitiated) {
                let (data, version) = try DocumentFileVersion.checkedRead(at: url) { try Data(contentsOf: url) }
                return (version, try ImageEditor.edit(data, quarterTurns: turns, crop: crop), ImageEditor.keepsFormat(of: data))
            }.value
            guard keepsFormat else { return try saveImageCopy(edited, of: url) }
            // It may have been turned further meanwhile.
            let remaining = imageRotations[tabID, default: 0] - rotation
            try replaceImage(
                tabID, at: url, with: edited, rotation: remaining, version: version,
                actionName: crop == nil ? "Rotate Image" : "Crop Image"
            )
            showStatus(crop == nil ? "Saved" : "Cropped. ⌘Z brings the rest back.")
        } catch {
            showStatus("Could not change \(tab.title). \(error.localizedDescription)", duration: 6)
        }
    }

    /// For formats macOS can show but not write.
    private func saveImageCopy(_ png: Data, of url: URL) throws {
        let stem = url.deletingPathExtension().lastPathComponent
        let folder = url.deletingLastPathComponent()
        var copy = folder.appendingPathComponent("\(stem).png")
        var number = 2
        while FileManager.default.fileExists(atPath: copy.path) {
            copy = folder.appendingPathComponent("\(stem) \(number).png")
            number += 1
        }
        try png.write(to: copy, options: .withoutOverwriting)
        refreshFileTree()
        openFile(copy, inNewTab: true, allowOutsideWorkspacePrompt: false)
        showStatus("Saved as \(copy.lastPathComponent). The original is unchanged.", duration: 6)
    }

    private func replaceImage(
        _ tabID: UUID, at url: URL, with data: Data, rotation: Double, version: DocumentFileVersion, actionName: String
    ) throws {
        let (previous, saved) = try version.replacing(at: url) { target in
            let previous = try Data(contentsOf: target)
            let temporary = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try data.write(to: temporary)
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
            return previous
        }
        for tab in tabs where tab.kind == .image && tab.fileURL == url { imageRevisions[tab.id, default: 0] += 1 }
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        let previousRotation = imageRotations[tabID, default: 0]
        imageRotations[tabID] = rotation
        registerUndoStep(in: tabID, actionName: actionName) { session in
            guard let tab = session.tabs.first(where: { $0.id == tabID }) else { return }
            let isRedoing = session.undoManager(for: tabID).isRedoing
            do {
                try session.replaceImage(
                    tabID, at: tab.fileURL, with: previous, rotation: previousRotation, version: saved, actionName: actionName
                )
                session.showStatus("\(isRedoing ? "Redid" : "Undid") \(actionName)")
            } catch {
                session.showStatus("Could not change \(tab.title). \(error.localizedDescription)", duration: 6)
            }
        }
    }
}
