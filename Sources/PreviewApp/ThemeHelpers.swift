import PreviewCore
import SwiftUI

extension WorkspaceColor {
    public var swiftUIColor: Color {
        let c = rgb
        return Color(red: c.red, green: c.green, blue: c.blue)
    }
}

extension DocumentTag {
    public var swiftUIColor: Color {
        switch self {
        case .none: .secondary
        case .todo: Color(red: 0.84, green: 0.58, blue: 0.25)
        case .doing: Color(red: 0.30, green: 0.58, blue: 0.82)
        case .done: Color(red: 0.34, green: 0.65, blue: 0.46)
        }
    }
}
