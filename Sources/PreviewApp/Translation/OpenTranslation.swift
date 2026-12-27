import Foundation
import Observation

/// What the bar above a translation needs, whatever kind of file it reads.
@MainActor
protocol OpenTranslation: AnyObject, Observable {
    var target: Locale.Language { get }
    var canSave: Bool { get }
    /// Text on screen is still being translated.
    var isBusy: Bool { get }
    /// How much is done while saving a file, which needs all of it.
    var savingProgress: (done: Int, total: Int)? { get }
    var isLinked: Bool { get set }
    func cancelSave()
}

extension PDFTranslation: OpenTranslation {
    var canSave: Bool { problem == nil && pageCount > 0 }
    /// Each page says so itself.
    var isBusy: Bool { false }
    var savingProgress: (done: Int, total: Int)? { saveProgress.map { ($0, pageCount) } }
}
