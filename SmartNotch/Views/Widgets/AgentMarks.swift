import SwiftUI
import AppKit

// Each provider gets a mark drawn in code (no image files), recognizable at a glance in the
// provider's colors; original glyphs, not logo artwork. SmartNotch isn't affiliated with any of
// them. Users can swap in their own picture locally (see `AgentIconStore`).

extension AgentProvider {
    /// Accent for progress, the status pill and the mark.
    var accent: Color {
        switch self {
        case .claude: return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .openai: return Color(red: 0.36, green: 0.82, blue: 0.72)
        case .google: return Color(red: 0.42, green: 0.60, blue: 1.0)
        case .cursor: return Color(red: 0.86, green: 0.87, blue: 0.90)
        case .other: return Color(red: 0.70, green: 0.64, blue: 1.0)
        }
    }

    /// Second stop of the accent gradient (progress bars, rings).
    var accentEnd: Color {
        switch self {
        case .claude: return Color(red: 0.96, green: 0.63, blue: 0.45)
        case .openai: return Color(red: 0.62, green: 0.93, blue: 0.85)
        case .google: return Color(red: 0.78, green: 0.55, blue: 1.0)
        case .cursor: return .white
        case .other: return Color(red: 0.86, green: 0.70, blue: 1.0)
        }
    }

    var gradient: LinearGradient { LinearGradient(colors: [accent, accentEnd], startPoint: .leading, endPoint: .trailing) }
}

/// Optional user-supplied icons: `~/Library/Application Support/SmartNotch/AgentIcons/<provider>.png`
/// (claude.png, openai.png, google.png, cursor.png, other.png). Read once and cached; nothing is
/// bundled or downloaded. `reset()` re-reads them (the agents feature calls it when switched on).
@MainActor
enum AgentIconStore {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SmartNotch/AgentIcons", isDirectory: true)
    }
    private static var cache: [AgentProvider: NSImage?] = [:]

    static func image(for provider: AgentProvider) -> NSImage? {
        if let hit = cache[provider] { return hit }
        let url = folder.appendingPathComponent(provider.rawValue + ".png")
        let img = FileManager.default.fileExists(atPath: url.path) ? NSImage(contentsOf: url) : nil
        cache[provider] = img
        return img
    }

    static func reset() { cache = [:] }
}

/// The provider's glyph alone, drawn in its colors.
struct AgentGlyph: View {
    let provider: AgentProvider
    var size: CGFloat = 16
    /// For the marks drawn in one color (black on a selected row).
    var ink: Color = .white

    var body: some View {
        Group {
            switch provider {
            case .claude:
                ClaudeGlyphShape().fill(provider.accent)
            case .openai:
                KnotGlyph(lineWidth: max(1, size * 0.085)).foregroundStyle(ink.opacity(0.95))
            case .google:
                FourPointStar().fill(LinearGradient(colors: [Color(red: 0.36, green: 0.58, blue: 1.0), Color(red: 0.70, green: 0.50, blue: 1.0),
                                                             Color(red: 0.95, green: 0.55, blue: 0.78)],
                                                    startPoint: .bottomLeading, endPoint: .topTrailing))
            case .cursor:
                CubeGlyph(ink: ink)
            case .other:
                Image(systemName: "sparkles").resizable().scaledToFit().foregroundStyle(provider.accent)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The mark on a softly tinted rounded tile (or the user's own icon, if they dropped one in).
struct AgentMark: View {
    let provider: AgentProvider
    var size: CGFloat = 26
    /// Draw the tile behind the glyph.
    var tile = true
    var ink: Color = .white

    var body: some View {
        if let custom = AgentIconStore.image(for: provider) {
            Image(nsImage: custom).resizable().interpolation(.high).scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        } else if tile {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(LinearGradient(colors: [provider.accent.opacity(0.26), provider.accent.opacity(0.10)],
                                         startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(provider.accent.opacity(0.35), lineWidth: 0.6)
                AgentGlyph(provider: provider, size: size * 0.6, ink: ink)
            }
            .frame(width: size, height: size)
        } else {
            AgentGlyph(provider: provider, size: size, ink: ink)
        }
    }
}

// MARK: Shapes

typealias ClaudeGlyphShape = SparkleBurst

/// A burst of tapered rays of alternating length (Claude's mark in the public release).
struct SparkleBurst: Shape {
    var rays = 10

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        var p = Path()
        for i in 0..<rays {
            let a = Double(i) / Double(rays) * 2 * .pi - .pi / 2
            let len = r * (i % 2 == 0 ? 1.0 : 0.72)
            let half = r * 0.12, tipW = r * 0.035
            let dir = CGPoint(x: cos(a), y: sin(a)), perp = CGPoint(x: -sin(a), y: cos(a))
            let tip = CGPoint(x: c.x + dir.x * len, y: c.y + dir.y * len)
            p.move(to: CGPoint(x: c.x + perp.x * half, y: c.y + perp.y * half))
            p.addLine(to: CGPoint(x: tip.x + perp.x * tipW, y: tip.y + perp.y * tipW))
            p.addQuadCurve(to: CGPoint(x: tip.x - perp.x * tipW, y: tip.y - perp.y * tipW),
                           control: CGPoint(x: tip.x + dir.x * tipW * 2, y: tip.y + dir.y * tipW * 2))
            p.addLine(to: CGPoint(x: c.x - perp.x * half, y: c.y - perp.y * half))
            p.closeSubpath()
        }
        return p
    }
}

/// Three rounded links woven around a center, like a knot.
struct KnotGlyph: View {
    var lineWidth: CGFloat = 1.5

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                ForEach(0..<6, id: \.self) { i in
                    RoundedRectangle(cornerRadius: s * 0.17, style: .continuous)
                        .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .frame(width: s * 0.34, height: s * 0.62)
                        .offset(y: -s * 0.16)
                        .rotationEffect(.degrees(Double(i) * 60))
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// A four-pointed star with concave sides.
struct FourPointStar: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let top = CGPoint(x: rect.midX, y: rect.minY), right = CGPoint(x: rect.maxX, y: rect.midY)
        let bottom = CGPoint(x: rect.midX, y: rect.maxY), left = CGPoint(x: rect.minX, y: rect.midY)
        var p = Path()
        p.move(to: top)
        p.addQuadCurve(to: right, control: c)
        p.addQuadCurve(to: bottom, control: c)
        p.addQuadCurve(to: left, control: c)
        p.addQuadCurve(to: top, control: c)
        p.closeSubpath()
        return p
    }
}

/// An isometric cube: three faces in different shades.
struct CubeGlyph: View {
    var ink: Color = .white
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            let w = s * 0.87 / 2, h = s / 2
            let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let top = CGPoint(x: c.x, y: c.y - h), bottom = CGPoint(x: c.x, y: c.y + h)
            let ul = CGPoint(x: c.x - w, y: c.y - h / 2), ur = CGPoint(x: c.x + w, y: c.y - h / 2)
            let ll = CGPoint(x: c.x - w, y: c.y + h / 2), lr = CGPoint(x: c.x + w, y: c.y + h / 2)
            ZStack {
                Path { p in p.addLines([top, ur, c, ul]); p.closeSubpath() }.fill(ink.opacity(0.95))
                Path { p in p.addLines([ul, c, bottom, ll]); p.closeSubpath() }.fill(ink.opacity(0.55))
                Path { p in p.addLines([c, ur, lr, bottom]); p.closeSubpath() }.fill(ink.opacity(0.28))
            }
        }
    }
}
