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
        try? store.saveSettings(appSettings)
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
        try? store.saveSettings(next)
    }

    public func applyViewDefaultsToOpenWindows() {
        for session in sessions.values {
            session.applySettingsDefaults(appSettings)
        }
    }

    public func saveNewSignature(name: String, pngData: Data) {
        let signature = SavedSignature(name: name, pngData: pngData)
        try? store.saveSignature(signature)
        savedSignatures.insert(signature, at: 0)
    }

    public func deleteSignature(_ signature: SavedSignature) {
        try? store.deleteSignature(id: signature.id)
        savedSignatures.removeAll { $0.id == signature.id }
    }
}
