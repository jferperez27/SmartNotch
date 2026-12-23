import SwiftUI

// Each tile is drawn as the thing it measures, so it can be told apart by shape before anything
// is read. The words are always in the same places: name at the top, value and a plain word below.

enum TileInk {
    static let quiet = Color.white.opacity(0.62)
    static let empty = Color.white.opacity(0.10)
    static let cpu = Color(red: 0.36, green: 0.84, blue: 0.78)
    static let cpuEfficiency = Color(red: 0.24, green: 0.56, blue: 0.62)
    static let gpu = Color(red: 0.98, green: 0.45, blue: 0.72)
    static let gpuDeep = Color(red: 0.52, green: 0.33, blue: 0.95)
    static let memory = Color(red: 0.60, green: 0.58, blue: 1.0)
    static let memoryWired = Color(red: 0.38, green: 0.36, blue: 0.82)
    static let memoryCompressed = Color(red: 0.86, green: 0.62, blue: 0.98)
    static let down = Color(red: 0.36, green: 0.68, blue: 1.0)
    static let up = Color(red: 1.0, green: 0.66, blue: 0.36)
}

struct TileName: View {
    let text: String
    var body: some View { Text(text).font(.notch(10.5, .semibold)).foregroundStyle(TileInk.quiet).lineLimit(1).minimumScaleFactor(0.85) }
}

/// "4.6 MB/s" with the unit smaller, and a plain word under it.
struct TileValue: View {
    let value: String
    var unit = ""
    let word: String
    var tone: Color = .white
    var size: CGFloat = 19

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.notchDigits(size, .bold)).foregroundStyle(tone)
                if !unit.isEmpty { Text(unit).font(.notch(10, .semibold)).foregroundStyle(TileInk.quiet) }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            Text(word).font(.notchDigits(10.5, .medium)).foregroundStyle(TileInk.quiet).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

/// A metric tile. Small: name, picture, value, top to bottom. Wide: the picture stands on the right.
struct TileScaffold<Value: View, Art: View>: View {
    let name: String
    let value: Value
    let wide: Bool
    @ViewBuilder let art: Art

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) { TileName(text: name); Spacer(minLength: 0); value }
                        .frame(width: 66, alignment: .leading)
                    art.frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityHidden(true)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    TileName(text: name)
                    art.frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityHidden(true)
                    value
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Clips full-bleed artwork to the tile's shape.
struct TileBleed<V: View>: View {
    @ViewBuilder let content: V
    var body: some View {
        content.clipShape(RoundedRectangle(cornerRadius: TileBackground.radius, style: .continuous))
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A small capsule button for tiles.
struct TileChip: View {
    var title: String? = nil
    var symbol: String? = nil
    var tint: Color = .white
    var help = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
                if let title { Text(title).font(.notch(10.5, .bold)).lineLimit(1) }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9).frame(height: 22)
            .background(Capsule().fill(tint.opacity(0.16)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .help(help)
        .accessibilityLabel(title ?? help)
    }
}
