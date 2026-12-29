import AppKit
import ImageIO
@testable import PreviewApp
import PreviewCore
@testable import PreviewImage
import UniformTypeIdentifiers
import XCTest

@MainActor
final class ImageEditingTests: XCTestCase {
    private var root: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!

    override func setUp() async throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Images-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        session = coordinator.session(for: coordinator.createTemporaryWindowID())
    }

    override func tearDown() async throws {
        session = nil
        coordinator = nil
        try? FileManager.default.removeItem(at: root)
    }

    /// 40 × 20: red top left, green top right, blue bottom left, white bottom right.
    private func picture(_ type: UTType, orientation: Int = 1, frames: Int = 1) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let quarters: [(CGFloat, CGFloat, CGColor)] = [
            (0, 10, CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)), (20, 10, CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)),
            (0, 0, CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)), (20, 0, CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ]
        for (x, y, color) in quarters {
            context.setFillColor(color)
            context.fill(CGRect(x: x, y: y, width: 20, height: 10))
        }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Camera"]
        ]
        for _ in 0..<frames { CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary) }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// The size, and the colours of the four quarters from the top left, as the file is stored.
    private func contents(_ data: Data) throws -> (size: [Int], colors: String) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertEqual(properties?[kCGImagePropertyOrientation] as? Int ?? 1, 1)
        let image = NSBitmapImageRep(cgImage: try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
        let (width, height) = (image.pixelsWide, image.pixelsHigh)
        let names = [(1, 1), (3, 1), (1, 3), (3, 3)].map { x, y -> String in
            guard let color = image.colorAt(x: width * x / 4, y: height * y / 4)?.usingColorSpace(.sRGB) else { return "?" }
            switch (color.redComponent > 0.6, color.greenComponent > 0.6, color.blueComponent > 0.6) {
            case (true, false, false): return "R"
            case (false, true, false): return "G"
            case (false, false, true): return "B"
            case (true, true, true): return "W"
            default: return "?"
            }
        }
        return ([width, height], names.joined())
    }

    func testTurnsAndCropsEveryFormatAndKeepsIt() throws {
        for type in [UTType.png, .jpeg, .tiff, .heic, .bmp] {
            let data = try picture(type)
            XCTAssertTrue(ImageEditor.keepsFormat(of: data), type.identifier)
            let turned = try ImageEditor.edit(data, quarterTurns: 1, crop: nil)
            XCTAssertEqual(try contents(turned).size, [20, 40], type.identifier)
            XCTAssertEqual(try contents(turned).colors, "BRWG", type.identifier)
            XCTAssertEqual(try contents(ImageEditor.edit(data, quarterTurns: 2, crop: nil)).colors, "WBGR", type.identifier)
            let right = try ImageEditor.edit(data, quarterTurns: 0, crop: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
            XCTAssertEqual(try contents(right).size, [20, 20], type.identifier)
            XCTAssertEqual(try contents(right).colors, "GGWW", type.identifier)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(right as CFData, nil))
            XCTAssertEqual(CGImageSourceGetType(source) as String?, type.identifier)
        }
    }

    func testAPhotoHeldUprightIsCroppedAsItIsSeen() throws {
        // Orientation 6: shown turned clockwise, so blue is at the top left.
        let photo = try picture(.jpeg, orientation: 6)
        XCTAssertEqual(try contents(ImageEditor.edit(photo, quarterTurns: 0, crop: nil)).colors, "BRWG")
        let top = try ImageEditor.edit(photo, quarterTurns: 0, crop: CGRect(x: 0, y: 0, width: 1, height: 0.5))
        XCTAssertEqual(try contents(top).size, [20, 20])
        XCTAssertEqual(try contents(top).colors, "BRBR")
        let source = try XCTUnwrap(CGImageSourceCreateWithData(top as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertEqual((properties?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String, "Camera")
    }

    func testDraggingChoosesMovesAndResizesTheSelection() {
        let size = CGSize(width: 200, height: 100)
        var crop = CropSelection()
        XCTAssertEqual(crop.part(at: CGPoint(x: 100, y: 50), in: size), .new)
        XCTAssertEqual(crop.part(at: CGPoint(x: 199, y: 99), in: size), .edge(x: 1, y: 1))
        crop = crop.dragged(.new, from: CGPoint(x: 150, y: 75), to: CGPoint(x: 50, y: 25), in: size)
        XCTAssertEqual(crop.rect, CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        XCTAssertEqual(crop.dragged(.new, from: .zero, to: CGPoint(x: 1, y: 1), in: size), crop, "a click changes nothing")
        XCTAssertEqual(crop.part(at: CGPoint(x: 100, y: 50), in: size), .inside)
        XCTAssertEqual(crop.dragged(.inside, from: .zero, to: CGPoint(x: 500, y: 0), in: size).rect.minX, 0.5, "it stops at the edge")
        XCTAssertEqual(crop.part(at: CGPoint(x: 50, y: 50), in: size), .edge(x: -1, y: 0))
        let wider = crop.dragged(.edge(x: -1, y: 0), from: CGPoint(x: 50, y: 50), to: CGPoint(x: 0, y: 50), in: size)
        XCTAssertEqual(wider.rect, CGRect(x: 0, y: 0.25, width: 0.75, height: 0.5))
        let crossed = crop.dragged(.edge(x: -1, y: 0), from: CGPoint(x: 50, y: 50), to: CGPoint(x: 200, y: 50), in: size)
        XCTAssertGreaterThan(crossed.rect.width, 0)
    }

    private func open(_ data: Data, as name: String) throws -> (URL, UUID) {
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        session.openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
        return (url, try XCTUnwrap(session.activeTab?.id))
    }

    func testCroppingATurnedPictureCanBeUndoneAndRedone() async throws {
        let original = try picture(.png)
        let (url, tabID) = try open(original, as: "Photo.png")
        session.toggleImageCropping()
        XCTAssertEqual(session.croppingImageTabID, tabID)
        session.rotateActiveDocument(by: -90) // Green and white end up on top of red and blue.
        await session.editImage(tabID, crop: CGRect(x: 0, y: 0, width: 1, height: 0.5))
        XCTAssertNil(session.croppingImageTabID)
        XCTAssertEqual(try contents(Data(contentsOf: url)).colors, "GWGW")
        XCTAssertEqual(session.imageRotations[tabID], 0, "the file is turned now")
        XCTAssertEqual(session.imageRevisions[tabID], 1)

        XCTAssertTrue(session.canUndoActiveDocument)
        session.undoActiveDocument()
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(session.imageRotations[tabID], -90)
        session.redoActiveDocument()
        XCTAssertEqual(try contents(Data(contentsOf: url)).colors, "GWGW")
        session.undoActiveDocument()
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["Photo.png"])
    }

    func testSaveKeepsARotationAndIsOffWithoutOne() async throws {
        let (url, tabID) = try open(try picture(.jpeg), as: "Photo.jpg")
        XCTAssertFalse(session.canSaveActiveDocument)
        session.rotateActiveDocument(by: 90)
        XCTAssertTrue(session.canSaveActiveDocument)
        session.saveActiveDocument()
        for _ in 0..<200 where session.isImageTurned(tabID) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(try contents(Data(contentsOf: url)).colors, "BRWG")
        XCTAssertFalse(session.canSaveActiveDocument)
    }

    func testUndoLeavesAFileAloneThatChangedSince() async throws {
        let (url, tabID) = try open(try picture(.png), as: "Photo.png")
        await session.editImage(tabID, crop: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        let newer = try picture(.png, orientation: 3)
        try newer.write(to: url)
        session.undoActiveDocument()
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testAnAnimationIsCroppedIntoACopy() async throws {
        let original = try picture(.gif, frames: 2)
        let (url, tabID) = try open(original, as: "Moving.gif")
        await session.editImage(tabID, crop: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(session.activeTab?.title, "Moving.png")
        XCTAssertEqual(try contents(Data(contentsOf: root.appendingPathComponent("Moving.png"))).colors, "RRBB")
    }
}
