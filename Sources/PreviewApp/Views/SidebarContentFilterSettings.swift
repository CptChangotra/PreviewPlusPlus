import SwiftUI

struct SidebarContentFilterSettings: View {
    @AppStorage("sidebarShowBookmarks") private var bookmarks = true
    @AppStorage("sidebarShowHighlights") private var highlights = true
    @AppStorage("sidebarShowNotes") private var notes = true
    @AppStorage("sidebarShowTextBoxes") private var textBoxes = true
    @AppStorage("sidebarShowLinks") private var links = true
    @AppStorage("sidebarShowHyperlinks") private var hyperlinks = true
    @AppStorage("sidebarShowOtherAnnotations") private var other = true

    var body: some View {
        Section("Left Pane Contents") {
            Toggle("Bookmarks", isOn: $bookmarks)
            Toggle("Highlights and Text Markup", isOn: $highlights)
            Toggle("Sticky Notes", isOn: $notes)
            Toggle("Text Boxes", isOn: $textBoxes)
            Toggle("Document Links", isOn: $links)
            Toggle("External Hyperlinks", isOn: $hyperlinks)
            Toggle("Other Annotations", isOn: $other)
        }
    }
}
