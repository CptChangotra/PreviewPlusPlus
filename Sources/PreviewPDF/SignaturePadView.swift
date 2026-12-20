import AppKit
import SwiftUI

/// Captures a signature as a transparent PNG: drawn with the trackpad or mouse, or imported from an image.
public struct SignaturePadView: View {
    @State private var strokes: [[CGPoint]] = []
    @State private var currentStroke: [CGPoint] = []
    @State private var signatureName: String = "My Signature"
    @State private var canvasSize: CGSize = CGSize(width: 360, height: 140)
    @State private var imported: Data?
    @State private var importError: String?

    public var onSave: (String, Data) -> Void
    public var onCancel: () -> Void

    public init(onSave: @escaping (String, Data) -> Void, onCancel: @escaping () -> Void) {
        self.onSave = onSave
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Create Signature")
                .font(.headline)

            TextField("Signature label", text: $signatureName)
                .textFieldStyle(.roundedBorder)

            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)

                if let imported, let image = NSImage(data: imported) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(14)
                        .accessibilityLabel("Imported signature")
                } else if strokes.isEmpty && currentStroke.isEmpty {
                    Text("Sign here, or drop an image of your signature")
                        .font(.callout)
                        .foregroundStyle(Color.black.opacity(0.4))
                }

                Canvas { context, _ in
                    for stroke in strokes + [currentStroke] {
                        guard stroke.count >= 2 else { continue }
                        var path = Path()
                        path.move(to: stroke[0])
                        for pt in stroke.dropFirst() {
                            path.addLine(to: pt)
                        }
                        context.stroke(
                            path,
                            with: .color(.black),
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            imported = nil
                            currentStroke.append(value.location)
                        }
                        .onEnded { _ in
                            if currentStroke.count >= 2 {
                                strokes.append(currentStroke)
                            }
                            currentStroke = []
                        }
                )
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                importImage(at: url)
                return true
            }

            if let importError {
                Text(importError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Clear") {
                    strokes.removeAll()
                    currentStroke.removeAll()
                    imported = nil
                    importError = nil
                }
                .disabled(strokes.isEmpty && imported == nil)

                Button("Import Image…") {
                    if let url = SignatureImage.chooseFile() { importImage(at: url) }
                }
                .help("Use a PNG, photo or scan of your signature")

                Spacer()

                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button("Save Signature") {
                    if let png = imported ?? renderPNGData() {
                        let cleanName = signatureName.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(cleanName.isEmpty ? "Signature" : cleanName, png)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(strokes.isEmpty && imported == nil)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func importImage(at url: URL) {
        Task {
            do {
                let png = try await SignatureImage.load(url)
                strokes.removeAll()
                currentStroke.removeAll()
                imported = png
                importError = nil
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private func renderPNGData() -> Data? {
        let image = NSImage(size: canvasSize)
        image.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: canvasSize).fill()

        NSColor.black.setStroke()
        for stroke in strokes where stroke.count >= 2 {
            let path = NSBezierPath()
            path.lineWidth = 3.0
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            // Flip Y from SwiftUI top-left to NSImage bottom-left
            path.move(to: CGPoint(x: stroke[0].x, y: canvasSize.height - stroke[0].y))
            for pt in stroke.dropFirst() {
                path.line(to: CGPoint(x: pt.x, y: canvasSize.height - pt.y))
            }
            path.stroke()
        }
        image.unlockFocus()

        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return bitmap.representation(using: .png, properties: [:])
    }
}
