import SwiftUI

/// The part of a picture to keep, as fractions of its size from the top left corner, and what a drag does to it.
struct CropSelection: Equatable {
    static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    enum Part: Equatable {
        case new
        case inside
        /// -1 for the left or top edge, 1 for the right or bottom one, 0 for neither.
        case edge(x: Int, y: Int)
    }

    var rect = whole

    var isWhole: Bool { rect == Self.whole }

    func part(at point: CGPoint, in size: CGSize, reach: CGFloat = 12) -> Part {
        let frame = CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
        guard frame.insetBy(dx: -reach, dy: -reach).contains(point) else { return .new }
        func edge(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> Int {
            let toLow = abs(value - low), toHigh = abs(value - high)
            return min(toLow, toHigh) > reach ? 0 : (toLow < toHigh ? -1 : 1)
        }
        let x = edge(point.x, frame.minX, frame.maxX), y = edge(point.y, frame.minY, frame.maxY)
        if x != 0 || y != 0 { return .edge(x: x, y: y) }
        return isWhole ? .new : .inside
    }

    /// The selection after dragging `part` of this one from `start` to `end`.
    func dragged(_ part: Part, from start: CGPoint, to end: CGPoint, in size: CGSize) -> CropSelection {
        guard size.width > 0, size.height > 0 else { return self }
        func unit(_ value: CGFloat) -> CGFloat { min(max(value, 0), 1) }
        let dx = (end.x - start.x) / size.width, dy = (end.y - start.y) / size.height
        switch part {
        case .new:
            let x = [unit(start.x / size.width), unit(end.x / size.width)].sorted()
            let y = [unit(start.y / size.height), unit(end.y / size.height)].sorted()
            // A click, or a line, selects nothing.
            guard (x[1] - x[0]) * size.width >= 4, (y[1] - y[0]) * size.height >= 4 else { return self }
            return CropSelection(rect: CGRect(x: x[0], y: y[0], width: x[1] - x[0], height: y[1] - y[0]))
        case .inside:
            return CropSelection(rect: CGRect(
                x: min(max(rect.minX + dx, 0), 1 - rect.width), y: min(max(rect.minY + dy, 0), 1 - rect.height),
                width: rect.width, height: rect.height
            ))
        case .edge(let edgeX, let edgeY):
            let leastWidth = min(rect.width, 8 / size.width), leastHeight = min(rect.height, 8 / size.height)
            var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
            if edgeX < 0 { minX = min(unit(minX + dx), maxX - leastWidth) }
            if edgeX > 0 { maxX = max(unit(maxX + dx), minX + leastWidth) }
            if edgeY < 0 { minY = min(unit(minY + dy), maxY - leastHeight) }
            if edgeY > 0 { maxY = max(unit(maxY + dy), minY + leastHeight) }
            return CropSelection(rect: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
        }
    }
}

/// Lies over the picture while it is being cropped.
struct ImageCropOverlay: View {
    @Binding var selection: CropSelection
    @State private var drag: (part: CropSelection.Part, from: CropSelection)?

    init(selection: Binding<CropSelection>) { _selection = selection }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let rect = selection.rect
            let frame = CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(frame)
                }
                .fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
                Path(frame).stroke(.black.opacity(0.5), lineWidth: 3)
                Path(frame).stroke(.white, lineWidth: 1.5)
                ForEach([frame.minX, frame.midX, frame.maxX], id: \.self) { x in
                    ForEach([frame.minY, frame.midY, frame.maxY], id: \.self) { y in
                        if x != frame.midX || y != frame.midY {
                            Circle().fill(.white).stroke(.black.opacity(0.4), lineWidth: 1)
                                .frame(width: 10, height: 10)
                                .position(x: x, y: y)
                        }
                    }
                }
            }
            .contentShape(Rectangle().inset(by: -12))
            .pointerStyle(.rectSelection)
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let drag = drag ?? (selection.part(at: value.startLocation, in: size), selection)
                        self.drag = drag
                        selection = drag.from.dragged(drag.part, from: value.startLocation, to: value.location, in: size)
                    }
                    .onEnded { _ in drag = nil }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Crop area")
        .accessibilityHint("Drag over the picture to choose the part to keep")
    }
}
