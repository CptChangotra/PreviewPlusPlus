import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

extension AppCoordinator {
    public func toggleAIEnabled() {
        setAIEnabled(!appSettings.isAIEnabled)
    }

    public func disableAllAI() {
        setAIEnabled(false)
    }

    public func setAIEnabled(_ enabled: Bool) {
        appSettings.isAIEnabled = enabled
        aiGatekeeper.setAIEnabled(enabled)
        saveOrWarn("Could not save your settings.") { try store.saveSettings(appSettings) }
    }

    public func updateAppSettings(_ transform: (inout AppSettings) -> Void) {
        var next = appSettings
        transform(&next)
        if next.defaultMarkdownViewMode != appSettings.defaultMarkdownViewMode {
            for session in sessions.values {
                session.updateDefaultMarkdownViewMode(next.defaultMarkdownViewMode)
            }
        }
        if next.defaultPDFDisplayMode != appSettings.defaultPDFDisplayMode {
            for session in sessions.values {
                session.updateDefaultPDFDisplayMode(next.defaultPDFDisplayMode)
            }
        }
        appSettings = next
        aiGatekeeper.setAIEnabled(next.isAIEnabled)
        saveOrWarn("Could not save your settings.") { try store.saveSettings(next) }
    }

    public func applyViewDefaultsToOpenWindows() {
        for session in sessions.values {
            session.applySettingsDefaults(appSettings)
        }
    }

    /// The signature stays usable until quit even when it could not be saved, so a drawn one is not lost.
    /// Returns the message to show in that case.
    public func saveNewSignature(name: String, pngData: Data) -> String? {
        let signature = SavedSignature(name: name, pngData: pngData)
        savedSignatures.insert(signature, at: 0)
        do {
            try store.saveSignature(signature)
            return nil
        } catch {
            return "Could not save signature “\(name)”. You can use it until you quit. \(error.localizedDescription)"
        }
    }

    public func deleteSignature(_ signature: SavedSignature) {
        guard saveOrWarn("Could not delete signature “\(signature.name)”.", {
            try store.deleteSignature(id: signature.id)
        }) else { return }
        savedSignatures.removeAll { $0.id == signature.id }
    }
}
