import AppKit
@testable import PreviewPDF
import XCTest

final class SignatureImageTests: XCTestCase {
    private func picture(width: Int = 400, height: Int = 200, type: NSBitmapImageRep.FileType = .png, draw: (CGContext) -> Void) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        draw(context)
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        return try XCTUnwrap(bitmap.representation(using: type, properties: [:]))
    }

    private func sign(_ context: CGContext, color: CGColor) {
        context.setStrokeColor(color)
        context.setLineWidth(8)
        context.move(to: CGPoint(x: 100, y: 80))
        context.addLine(to: CGPoint(x: 300, y: 120))
        context.strokePath()
    }

    private func inkCoverage(_ image: NSBitmapImageRep) -> Double {
        var visible = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { visible += 1 }
        }
        return Double(visible) / Double(image.pixelsHigh * image.pixelsWide)
    }

    func testTransparentPNGKeepsItsInkAndLosesItsMargins() throws {
        let source = try picture { sign($0, color: CGColor(srgbRed: 0.1, green: 0.2, blue: 0.7, alpha: 1)) }
        let result = try XCTUnwrap(NSBitmapImageRep(data: SignatureImage.png(from: source)))
        XCTAssertLessThan(result.pixelsWide, 230)
        XCTAssertLessThan(result.pixelsHigh, 80)
        let middle = try XCTUnwrap(result.colorAt(x: result.pixelsWide / 2, y: result.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        XCTAssertEqual(middle.alphaComponent, 1, accuracy: 0.02)
        let drawn = try XCTUnwrap(NSBitmapImageRep(data: source)?.colorAt(x: 200, y: 100)?.usingColorSpace(.sRGB))
        XCTAssertEqual(middle.blueComponent, drawn.blueComponent, accuracy: 0.03)
        XCTAssertEqual(middle.redComponent, drawn.redComponent, accuracy: 0.03)
        XCTAssertEqual(try XCTUnwrap(result.colorAt(x: 1, y: 1)).alphaComponent, 0, accuracy: 0.02)
    }

    func testPaperIsRemovedFromAnUnevenlyLitPhoto() throws {
        let source = try picture(type: .jpeg) { context in
            let shading = CGGradient(
                colorsSpace: nil,
                colors: [CGColor(gray: 0.95, alpha: 1), CGColor(gray: 0.6, alpha: 1)] as CFArray, locations: nil
            )!
            context.drawLinearGradient(shading, start: .zero, end: CGPoint(x: 400, y: 0), options: [])
            sign(context, color: CGColor(gray: 0.08, alpha: 1))
        }
        let result = try XCTUnwrap(NSBitmapImageRep(data: SignatureImage.png(from: source)))
        XCTAssertLessThan(result.pixelsWide, 240, "Only the ink is left, not the shadow")
        let coverage = inkCoverage(result)
        XCTAssertGreaterThan(coverage, 0.08)
        XCTAssertLessThan(coverage, 0.35)
        for corner in [(1, 1), (result.pixelsWide - 2, result.pixelsHigh - 2)] {
            XCTAssertLessThan(try XCTUnwrap(result.colorAt(x: corner.0, y: corner.1)).alphaComponent, 0.1)
        }
    }

    func testBlankAndUnreadableImagesAreRejected() throws {
        let blank = try picture { $0.setFillColor(gray: 1, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: 400, height: 200)) }
        XCTAssertThrowsError(try SignatureImage.png(from: blank)) { XCTAssertEqual($0 as? SignatureImage.ImportError, .empty) }
        XCTAssertThrowsError(try SignatureImage.png(from: Data("nope".utf8))) { XCTAssertEqual($0 as? SignatureImage.ImportError, .unreadable) }
    }

    func testPlacementKeepsProportions() {
        XCTAssertEqual(SignatureImage.placementSize(for: CGSize(width: 360, height: 140)), CGSize(width: 180, height: 70))
        XCTAssertEqual(SignatureImage.placementSize(for: CGSize(width: 200, height: 200)), CGSize(width: 70, height: 70))
        XCTAssertEqual(SignatureImage.placementSize(for: CGSize(width: 900, height: 100)), CGSize(width: 180, height: 20))
    }
}
