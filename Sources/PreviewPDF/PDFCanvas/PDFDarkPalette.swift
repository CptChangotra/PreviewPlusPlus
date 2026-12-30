import Foundation

/// Turns a page's colours into their dark-page counterparts.
///
/// Only lightness is inverted, in OKLab, where equal steps look equal. A plain RGB inversion also
/// flips every hue, so red links become cyan and yellow highlights become blue. Here white becomes
/// the paper, black becomes white, and everything else keeps its hue.
enum PDFDarkPalette {
    static let paper = 30.0 / 255.0
    /// Pure white: a softer gray made small text look washed out.
    static let ink = 1.0

    typealias RGB = SIMD3<Double>

    static func color(_ color: RGB) -> RGB {
        let low = color.min(), high = color.max()
        if high - low < 0.5 / 255 { return RGB(repeating: gray(color.y)) }
        let lab = oklab(color)
        let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
        // Grays and colours of the same lightness stay level with each other. Light colours are
        // lifted as well, or a highlight would sink into the paper.
        let level = encoded(lab.x * lab.x * lab.x)
        let lightness = min(0.95, cbrt(decoded(gray(level))) + chroma * lab.x * lab.x)
        return inGamut(lightness: lightness, a: lab.y, b: lab.z)
    }

    static func gray(_ level: Double) -> Double { ink - (ink - paper) * level }

    /// Rewrites opaque BGRA pixels. Page pixels are nearly all neutral, so those take a table lookup
    /// and the rest are interpolated from a precomputed cube.
    static func apply(to pixels: UnsafeMutablePointer<UInt32>, width: Int, height: Int, rowLength: Int) {
        grays.withUnsafeBufferPointer { grays in
            cube.withUnsafeBufferPointer { cube in
                var lastSource: UInt32 = 0, lastResult: UInt32 = 0, hasLast = false
                for y in 0..<height {
                    let row = pixels + y * rowLength
                    for x in 0..<width {
                        let source = row[x] & 0xFFFFFF
                        if hasLast, source == lastSource { row[x] = lastResult; continue }
                        let r = Int(source >> 16), g = Int(source >> 8 & 0xFF), b = Int(source & 0xFF)
                        let result = r == g && g == b ? grays[r] : interpolated(r, g, b, in: cube)
                        row[x] = result
                        lastSource = source
                        lastResult = result
                        hasLast = true
                    }
                }
            }
        }
    }

    /// The same for a picture that is see-through around its marks: premultiplied BGRA, with no padding in its rows.
    static func applyKeepingAlpha(to pixels: UnsafeMutablePointer<UInt32>, width: Int, height: Int, rowLength: Int) {
        let alphas = (0..<rowLength * height).map { pixels[$0] >> 24 }
        func channels(_ pixel: UInt32, _ change: (UInt32) -> UInt32) -> UInt32 {
            change(pixel & 0xFF) | change(pixel >> 8 & 0xFF) << 8 | change(pixel >> 16 & 0xFF) << 16
        }
        for (index, alpha) in alphas.enumerated() where alpha > 0 {
            pixels[index] = channels(pixels[index]) { min(255, ($0 * 255 + alpha / 2) / alpha) }
        }
        apply(to: pixels, width: width, height: height, rowLength: rowLength)
        for (index, alpha) in alphas.enumerated() {
            pixels[index] = alpha << 24 | channels(pixels[index]) { ($0 * alpha + 127) / 255 }
        }
    }

    // MARK: Tables

    private static let steps = 32
    private static let grays: [UInt32] = (0..<256).map { packed(SIMD3(repeating: Float(gray(Double($0) / 255) * 255))) }
    private static let cube: [SIMD3<Float>] = {
        var values: [SIMD3<Float>] = []
        values.reserveCapacity((steps + 1) * (steps + 1) * (steps + 1))
        for r in 0...steps {
            for g in 0...steps {
                for b in 0...steps {
                    values.append(SIMD3<Float>(color(RGB(Double(r), Double(g), Double(b)) / Double(steps)) * 255))
                }
            }
        }
        return values
    }()

    private static func packed(_ color: SIMD3<Float>) -> UInt32 {
        let c = color.rounded(.toNearestOrAwayFromZero).clamped(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 255))
        return 0xFF00_0000 | UInt32(c.x) << 16 | UInt32(c.y) << 8 | UInt32(c.z)
    }

    private static func interpolated(_ r: Int, _ g: Int, _ b: Int, in cube: UnsafeBufferPointer<SIMD3<Float>>) -> UInt32 {
        let position = SIMD3<Float>(Float(r), Float(g), Float(b)) * (Float(steps) / 255)
        let x = min(steps - 1, Int(position.x)), y = min(steps - 1, Int(position.y)), z = min(steps - 1, Int(position.z))
        let f = position - SIMD3(Float(x), Float(y), Float(z))
        let side = steps + 1, i = (x * side + y) * side + z
        func edge(_ j: Int) -> SIMD3<Float> { cube[j] + (cube[j + 1] - cube[j]) * f.z }
        let near = edge(i) + (edge(i + side) - edge(i)) * f.y
        let far = edge(i + side * side) + (edge(i + side * side + side) - edge(i + side * side)) * f.y
        return packed(near + (far - near) * f.x)
    }

    // MARK: OKLab

    private static func decoded(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    private static func encoded(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }

    static func oklab(_ c: RGB) -> RGB {
        let r = decoded(c.x), g = decoded(c.y), b = decoded(c.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return RGB(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                   1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                   0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private static func linear(_ lightness: Double, _ a: Double, _ b: Double) -> RGB {
        let l = lightness + 0.3963377774 * a + 0.2158037573 * b
        let m = lightness - 0.1055613458 * a - 0.0638541728 * b
        let s = lightness - 0.0894841775 * a - 1.2914855480 * b
        let l3 = l * l * l, m3 = m * m * m, s3 = s * s * s
        return RGB(4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
                   -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
                   -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3)
    }

    /// Gives up saturation, never hue or lightness, when the display cannot show a colour.
    private static func inGamut(lightness: Double, a: Double, b: Double) -> RGB {
        func fits(_ c: RGB) -> Bool { c.min() >= -0.0001 && c.max() <= 1.0001 }
        var result = linear(lightness, a, b)
        if !fits(result) {
            var low = 0.0, high = 1.0
            for _ in 0..<12 {
                let mid = (low + high) / 2
                if fits(linear(lightness, a * mid, b * mid)) { low = mid } else { high = mid }
            }
            result = linear(lightness, a * low, b * low)
        }
        let c = result.clamped(lowerBound: RGB(repeating: 0), upperBound: RGB(repeating: 1))
        return RGB(encoded(c.x), encoded(c.y), encoded(c.z))
    }
}
