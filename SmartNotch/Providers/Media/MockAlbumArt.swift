import AppKit

/// Procedurally drawn album covers for the mock library (Settings previews, demos, screenshots).
/// Original artwork in common cover styles; deterministic, so every run looks the same.
enum MockAlbumArt {
    enum Style {
        case sunset(artist: String)
        case bokeh(title: String, artist: String)
        case postcard(title: String, artist: String)
        case moon(title: String, artist: String)
    }

    static let side: CGFloat = 600

    static func png(_ style: Style) -> Data? {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            var rng = SeededRandom(seed: seed(for: style))
            switch style {
            case .sunset(let artist): drawSunset(in: rect, artist: artist, rng: &rng)
            case .bokeh(let title, let artist): drawBokeh(in: rect, title: title, artist: artist, rng: &rng)
            case .postcard(let title, let artist): drawPostcard(in: rect, title: title, artist: artist, rng: &rng)
            case .moon(let title, let artist): drawMoon(in: rect, title: title, artist: artist, rng: &rng)
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: Styles

    /// Warm sunset over water, film grain, small artist credit.
    private static func drawSunset(in r: CGRect, artist: String, rng: inout SeededRandom) {
        let horizon = r.height * 0.42
        let sky = CGRect(x: 0, y: horizon, width: r.width, height: r.height - horizon)
        NSGradient(colors: [hex(0xFFC46B), hex(0xFF7A4D), hex(0xB8395E), hex(0x2B2656), hex(0x141A3A)])?
            .draw(in: sky, angle: 90)
        // The sun, half set.
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: sky).addClip()
        let sun = CGRect(x: r.midX - r.width * 0.16, y: horizon - r.width * 0.12, width: r.width * 0.32, height: r.width * 0.32)
        NSGradient(colors: [hex(0xFFF4C7), hex(0xFFB15C)])?.draw(in: NSBezierPath(ovalIn: sun), relativeCenterPosition: .zero)
        NSGraphicsContext.restoreGraphicsState()
        // Sea and the sun's reflection.
        NSGradient(colors: [hex(0x1C1433), hex(0x5A2848), hex(0x9C4757)])?
            .draw(in: CGRect(x: 0, y: 0, width: r.width, height: horizon), angle: 90)
        for i in 0..<22 {
            let y = horizon - 8 - CGFloat(i) * 11
            let w = r.width * (0.34 - CGFloat(i) * 0.012) * CGFloat(rng.range(0.7, 1.15))
            hex(0xFFB86B, alpha: 0.55 - CGFloat(i) * 0.022).setFill()
            NSBezierPath(roundedRect: CGRect(x: r.midX - w / 2 + CGFloat(rng.range(-12, 12)), y: y, width: w, height: 3),
                         xRadius: 1.5, yRadius: 1.5).fill()
        }
        grain(in: r, amount: 9000, alpha: 0.07, rng: &rng)
        text(artist.uppercased(), font: font("HelveticaNeue-Medium", 21), color: .white.withAlphaComponent(0.85),
             kern: 5, at: CGPoint(x: 38, y: 38))
    }

    /// Night-city bokeh with a condensed title.
    private static func drawBokeh(in r: CGRect, title: String, artist: String, rng: inout SeededRandom) {
        NSGradient(colors: [hex(0x2A0F3D), hex(0x120F2E), hex(0x070915)])?.draw(in: r, angle: 270)
        let palette = [hex(0xFF4FA3), hex(0x3AD7FF), hex(0xFFB84D), hex(0x8A6BFF)]
        for _ in 0..<46 {
            let radius = CGFloat(rng.range(14, 72))
            let c = CGPoint(x: CGFloat(rng.range(0, Double(r.width))), y: CGFloat(rng.range(Double(r.height) * 0.18, Double(r.height))))
            let color = palette[Int(rng.next() * Double(palette.count)) % palette.count]
            let a = CGFloat(rng.range(0.12, 0.42))
            let oval = NSBezierPath(ovalIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
            NSGradient(colors: [color.withAlphaComponent(a * 0.7), color.withAlphaComponent(a)])?
                .draw(in: oval, relativeCenterPosition: .zero)
            color.withAlphaComponent(a * 0.9).setStroke(); oval.lineWidth = 1.2; oval.stroke()
        }
        grain(in: r, amount: 6000, alpha: 0.05, rng: &rng)
        text(title.uppercased(), font: font("Futura-CondensedExtraBold", 66), color: .white, kern: 2, at: CGPoint(x: 36, y: 74))
        text(artist.uppercased(), font: font("Futura-Medium", 22), color: .white.withAlphaComponent(0.75), kern: 8, at: CGPoint(x: 40, y: 40))
    }

    /// Cream card with a framed pastel photo and a serif title.
    private static func drawPostcard(in r: CGRect, title: String, artist: String, rng: inout SeededRandom) {
        hex(0xEFE6D6).setFill(); r.fill()
        let frame = CGRect(x: 62, y: 196, width: r.width - 124, height: r.height - 250)
        NSColor.white.setFill(); NSBezierPath(rect: frame).fill()
        let photo = frame.insetBy(dx: 12, dy: 12)
        NSGradient(colors: [hex(0x7FB4BD), hex(0xB9CDC4), hex(0xF2C7A6), hex(0xE9A58C)])?.draw(in: photo, angle: 270)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: photo).addClip()
        NSGradient(colors: [hex(0xFFF7E8, alpha: 0.95), hex(0xFFF7E8, alpha: 0)])?
            .draw(in: NSBezierPath(ovalIn: CGRect(x: photo.midX + 40, y: photo.minY + 40, width: 170, height: 170)), relativeCenterPosition: .zero)
        // Low hills.
        hex(0x5E8C7E, alpha: 0.85).setFill()
        let hills = NSBezierPath()
        hills.move(to: CGPoint(x: photo.minX, y: photo.minY))
        hills.curve(to: CGPoint(x: photo.maxX, y: photo.minY + 40),
                    controlPoint1: CGPoint(x: photo.minX + 120, y: photo.minY + 120),
                    controlPoint2: CGPoint(x: photo.maxX - 160, y: photo.minY - 10))
        hills.line(to: CGPoint(x: photo.maxX, y: photo.minY)); hills.close(); hills.fill()
        NSGraphicsContext.restoreGraphicsState()
        grain(in: r, amount: 7000, alpha: 0.05, dark: true, rng: &rng)
        centered(title, font: font("Georgia-Italic", 62), color: hex(0x2B2622), kern: 0, y: 104, in: r)
        centered(artist.uppercased(), font: font("Avenir-Medium", 19), color: hex(0x6B5B4B), kern: 7, y: 62, in: r)
    }

    /// Black-and-white grainy moon, serif type.
    private static func drawMoon(in r: CGRect, title: String, artist: String, rng: inout SeededRandom) {
        NSGradient(colors: [hex(0x2A2A2A), hex(0x050505)])?
            .draw(in: NSBezierPath(rect: r), relativeCenterPosition: CGPoint(x: 0.25, y: 0.2))
        let moon = CGRect(x: r.width * 0.4, y: r.height * 0.36, width: r.width * 0.44, height: r.width * 0.44)
        NSGradient(colors: [hex(0xF0F0EC), hex(0xA9A9A4)])?
            .draw(in: NSBezierPath(ovalIn: moon), relativeCenterPosition: CGPoint(x: -0.35, y: 0.35))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: moon).addClip()
        for _ in 0..<14 {
            let s = CGFloat(rng.range(10, 46))
            NSColor.black.withAlphaComponent(CGFloat(rng.range(0.05, 0.14))).setFill()
            NSBezierPath(ovalIn: CGRect(x: moon.minX + CGFloat(rng.range(0, Double(moon.width))),
                                        y: moon.minY + CGFloat(rng.range(0, Double(moon.height))), width: s, height: s)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        grain(in: r, amount: 14000, alpha: 0.09, rng: &rng)
        text(artist.uppercased(), font: font("Didot", 22), color: .white.withAlphaComponent(0.8), kern: 9, at: CGPoint(x: 40, y: r.height - 64))
        text(title, font: font("Didot-Italic", 50), color: .white.withAlphaComponent(0.92), kern: 0, at: CGPoint(x: 40, y: 44))
    }

    // MARK: Helpers

    private static func grain(in r: CGRect, amount: Int, alpha: CGFloat, dark: Bool = false, rng: inout SeededRandom) {
        for _ in 0..<amount {
            let light = !dark && rng.next() > 0.5
            (light ? NSColor.white : NSColor.black).withAlphaComponent(alpha * CGFloat(rng.range(0.4, 1))).setFill()
            CGRect(x: rng.range(0, Double(r.width)), y: rng.range(0, Double(r.height)), width: 1.6, height: 1.6).fill()
        }
    }

    private static func font(_ name: String, _ size: CGFloat) -> NSFont {
        NSFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: .semibold)
    }

    private static func text(_ s: String, font: NSFont, color: NSColor, kern: CGFloat, at p: CGPoint) {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern]).draw(at: p)
    }

    private static func centered(_ s: String, font: NSFont, color: NSColor, kern: CGFloat, y: CGFloat, in r: CGRect) {
        let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern])
        str.draw(at: CGPoint(x: r.midX - str.size().width / 2, y: y))
    }

    private static func hex(_ v: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
    }

    private static func seed(for style: Style) -> UInt64 {
        let key: String
        switch style {
        case .sunset(let a): key = "sunset" + a
        case .bokeh(let t, let a): key = "bokeh" + t + a
        case .postcard(let t, let a): key = "postcard" + t + a
        case .moon(let t, let a): key = "moon" + t + a
        }
        return key.unicodeScalars.reduce(1469598103934665603) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
    }
}

/// Small deterministic generator (SplitMix64) so the covers are identical on every run.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> Double {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }

    mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * next() }
}
