import AppKit

/// Derives the accent color from album art: downsample, k-means in RGB, then pick the
/// cluster that is both populous and colorful, and lift it so it reads on pure black.
enum AccentExtractor {
    struct RGB: Equatable { var r: Double, g: Double, b: Double }

    static func dominantColor(of image: NSImage, sampleSize: Int = 24) -> NSColor? {
        guard let pixels = downsample(image, size: sampleSize), !pixels.isEmpty else { return nil }
        let c = dominant(pixels: pixels)
        return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
    }

    static func downsample(_ image: NSImage, size: Int) -> [RGB]? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var buf = [UInt8](repeating: 0, count: size * size * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard ok else { return nil }
        return stride(from: 0, to: buf.count, by: 4).compactMap { i in
            let a = Double(buf[i + 3]) / 255
            guard a > 0.5 else { return nil }
            return RGB(r: Double(buf[i]) / 255 / a, g: Double(buf[i + 1]) / 255 / a, b: Double(buf[i + 2]) / 255 / a)
        }
    }

    /// Deterministic k-means (farthest-point init) followed by vibrancy-weighted selection.
    static func dominant(pixels: [RGB], k: Int = 4, iterations: Int = 8) -> RGB {
        guard let first = pixels.first else { return RGB(r: 1, g: 1, b: 1) }
        var centers = [first]
        while centers.count < min(k, pixels.count) {
            let far = pixels.max { dist($0, centers) < dist($1, centers) }!
            centers.append(far)
        }
        var assign = [Int](repeating: 0, count: pixels.count)
        for _ in 0..<iterations {
            for (i, p) in pixels.enumerated() {
                assign[i] = centers.indices.min { sq(p, centers[$0]) < sq(p, centers[$1]) }!
            }
            for c in centers.indices {
                let members = zip(pixels, assign).filter { $0.1 == c }.map(\.0)
                guard !members.isEmpty else { continue }
                let n = Double(members.count)
                centers[c] = RGB(r: members.map(\.r).reduce(0, +) / n,
                                 g: members.map(\.g).reduce(0, +) / n,
                                 b: members.map(\.b).reduce(0, +) / n)
            }
        }
        var counts = [Int](repeating: 0, count: centers.count)
        assign.forEach { counts[$0] += 1 }
        let best = centers.indices.max { score(centers[$0], counts[$0]) < score(centers[$1], counts[$1]) }!
        return lift(centers[best])
    }

    private static func score(_ c: RGB, _ count: Int) -> Double {
        let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b)
        let sat = mx == 0 ? 0 : (mx - mn) / mx
        let darkPenalty = mx < 0.15 ? 0.2 : 1
        return Double(count) * (0.25 + sat) * darkPenalty
    }

    /// Ensure enough brightness to be visible on black without washing out the hue.
    static func lift(_ c: RGB) -> RGB {
        let col = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        col.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let out = NSColor(hue: h, saturation: min(1, max(s, s > 0.1 ? 0.45 : 0)), brightness: max(b, 0.62), alpha: 1)
            .usingColorSpace(.sRGB) ?? col
        return RGB(r: out.redComponent, g: out.greenComponent, b: out.blueComponent)
    }

    private static func sq(_ a: RGB, _ b: RGB) -> Double {
        (a.r - b.r) * (a.r - b.r) + (a.g - b.g) * (a.g - b.g) + (a.b - b.b) * (a.b - b.b)
    }
    private static func dist(_ p: RGB, _ cs: [RGB]) -> Double { cs.map { sq(p, $0) }.min() ?? 0 }
}
