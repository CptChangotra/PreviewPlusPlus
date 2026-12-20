import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Turns a picture of a signature into the transparent PNG that Preview++ saves and places.
///
/// Images that already have transparency keep it. Anything else, such as a photo or a scan, has its
/// paper removed so the ink sits on the page instead of in a white box.
public enum SignatureImage {
    public enum ImportError: LocalizedError {
        case unreadable, empty

        public var errorDescription: String? {
            switch self {
            case .unreadable: "That file is not an image Preview++ can read."
            case .empty: "No signature was found in that image."
            }
        }
    }

    /// Signatures are placed inside this box, in page points.
    public static let placementBox = CGSize(width: 180, height: 70)
    private static let largestSide = 1600

    public static func placementSize(for pixels: CGSize) -> CGSize {
        guard pixels.width > 0, pixels.height > 0 else { return placementBox }
        let scale = min(placementBox.width / pixels.width, placementBox.height / pixels.height)
        return CGSize(width: pixels.width * scale, height: pixels.height * scale)
    }

    @MainActor
    public static func chooseFile() -> URL? {
        let panel = NSOpenPanel()
        panel.message = "Choose a picture of your signature. A plain paper background is removed."
        panel.prompt = "Import"
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .webP, .gif, .bmp]
        return panel.runModal() == .OK ? panel.url : nil
    }

    public static func load(_ url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw ImportError.unreadable }
            return try png(from: data)
        }.value
    }

    public static func png(from data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: largestSide
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                  bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ), let memory = bitmap.data else { throw ImportError.unreadable }
        let width = image.width, height = image.height
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = UnsafeMutableBufferPointer(start: memory.assumingMemoryBound(to: UInt8.self), count: width * height * 4)

        var clear = 0
        for i in stride(from: 3, to: pixels.count, by: 4) where pixels[i] < 250 { clear += 1 }
        if clear * 100 < width * height { removePaper(pixels, width: width, height: height) }

        guard let ink = inkBounds(pixels, width: width, height: height) else { throw ImportError.empty }
        guard let whole = bitmap.makeImage(), let cropped = whole.cropping(to: ink) else { throw ImportError.unreadable }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw ImportError.unreadable
        }
        CGImageDestinationAddImage(destination, cropped, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImportError.unreadable }
        return output as Data
    }

    // MARK: Paper removal

    /// Compares each pixel with the paper around it rather than with one fixed white, so a photo
    /// with a shadow across the page still comes out clean.
    private static func removePaper(_ pixels: UnsafeMutableBufferPointer<UInt8>, width: Int, height: Int) {
        func luminance(_ i: Int) -> Int { (Int(pixels[i]) * 54 + Int(pixels[i + 1]) * 183 + Int(pixels[i + 2]) * 19) >> 8 }
        let cell = max(24, max(width, height) / 24)
        let columns = (width + cell - 1) / cell, rows = (height + cell - 1) / cell
        var paper = [Float](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                var histogram = [Int](repeating: 0, count: 256)
                var total = 0
                for y in (row * cell)..<min(height, (row + 1) * cell) {
                    for x in (column * cell)..<min(width, (column + 1) * cell) {
                        histogram[luminance((y * width + x) * 4)] += 1
                        total += 1
                    }
                }
                // Ink covers the darker part of a cell, so its brighter part is the paper.
                var remaining = total / 4, level = 255
                while level > 0, remaining >= histogram[level] { remaining -= histogram[level]; level -= 1 }
                paper[row * columns + column] = Float(level)
            }
        }
        // A drawing on a dark background has no paper to remove.
        guard paper.sorted()[paper.count / 2] >= 110 else { return }
        let floor = paper.max()! * 0.45
        for i in paper.indices { paper[i] = max(paper[i], floor) }

        func paperLevel(_ x: Int, _ y: Int) -> Float {
            let px = min(max((Float(x) + 0.5) / Float(cell) - 0.5, 0), Float(columns - 1))
            let py = min(max((Float(y) + 0.5) / Float(cell) - 0.5, 0), Float(rows - 1))
            let x0 = Int(px), y0 = Int(py), x1 = min(columns - 1, x0 + 1), y1 = min(rows - 1, y0 + 1)
            let fx = px - Float(x0), fy = py - Float(y0)
            let top = paper[y0 * columns + x0] * (1 - fx) + paper[y0 * columns + x1] * fx
            let bottom = paper[y1 * columns + x0] * (1 - fx) + paper[y1 * columns + x1] * fx
            return max(1, top * (1 - fy) + bottom * fy)
        }

        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let level = paperLevel(x, y)
                // Coloured ink can be nearly as bright as the paper, so judge by its darkest channel.
                let darkest = Float(min(pixels[i], pixels[i + 1], pixels[i + 2]))
                let difference = 1 - min(1, darkest / level)
                let t = min(1, max(0, (difference - 0.14) / 0.36))
                let alpha = t * t * (3 - 2 * t)
                for channel in 0..<3 {
                    // Take the paper back out of half-covered pixels. The bitmap is premultiplied.
                    let value = Float(pixels[i + channel]) - (1 - alpha) * level
                    pixels[i + channel] = UInt8(min(alpha * 255, max(0, value)))
                }
                pixels[i + 3] = UInt8(alpha * 255)
            }
        }
    }

    /// The smallest rectangle around the visible ink, with a little room, from the top left.
    private static func inkBounds(_ pixels: UnsafeMutableBufferPointer<UInt8>, width: Int, height: Int) -> CGRect? {
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 40 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let margin = max(2, max(maxX - minX, maxY - minY) / 50)
        return CGRect(x: minX - margin, y: minY - margin, width: maxX - minX + 1 + margin * 2, height: maxY - minY + 1 + margin * 2)
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
    }
}
