import AppKit
import SwiftUI

/// The current lyric line under the collapsed wings, as a tab attached to the notch or a floating
/// pill. Either way it hugs the line: the shape widens or narrows as each new line slides in.
struct LyricsStrip: View {
    @ObservedObject var media: MediaService
    @ObservedObject var lyrics: LyricsService
    let style: DisplayConfig.LyricsStripStyle
    let height: CGFloat
    let maxWidth: CGFloat

    var body: some View {
        if let np = media.nowPlaying, case .loaded(let l) = lyrics.state, l.isSynced {
            // Redraws exactly when the line changes, so none shows late.
            TimelineView(.explicit(l.lineChanges(for: np, from: .now))) { ctx in
                let i = l.lineIndex(for: np, at: ctx.date)
                let text = i.map { l.synced[$0].text } ?? ""
                songLine(i, text)
            }
            // Out of the way while the pointer is over it: clicks go to whatever is underneath, so
            // that has to be visible.
            .opacity(lyrics.stripHovered ? 0.08 : 1)
            .animation(.easeOut(duration: lyrics.stripHovered ? 0.12 : 0.25), value: lyrics.stripHovered)
        }
    }

    private func songLine(_ index: Int?, _ text: String) -> some View {
        LyricsStripLine(id: index ?? -1, text: text, accent: media.accent, style: style, height: height, maxWidth: maxWidth)
    }
}

private struct LyricsStripLine: View {
    let id: Int
    let text: String
    let accent: Color
    let style: DisplayConfig.LyricsStripStyle
    let height: CGFloat
    let maxWidth: CGFloat

    static let fontSize: CGFloat = 12
    static let padding: CGFloat = 14
    static let minWidth: CGFloat = 52
    static let tabFlare = NotchLayout.lyricsTabFlare

    /// While the notch itself resizes (an alert arriving or leaving) the line fades out, and it keeps
    /// the narrower of the old and new layouts until the notch settles, so it is never wider than an
    /// outline that's still catching up.
    @State private var textOpacity: Double = 1
    @State private var settledMaxWidth: CGFloat?

    /// Widest the text may be laid out right now.
    private var textMaxWidth: CGFloat { min(width, settledMaxWidth.map { min($0, maxWidth) } ?? maxWidth) - 2 * Self.padding }

    /// Width the outline should hug for the current line.
    private var width: CGFloat {
        guard !text.isEmpty else { return Self.minWidth }
        return min(maxWidth, max(Self.minWidth, Self.measure(text) + 2 * Self.padding))
    }

    var body: some View {
        let outline = LyricsOutline(width: width, style: style)
        // Only the outline's width animates (one path interpolation, no relayout per frame). On a new
        // line it glides on its own timing; when the notch itself resizes (an alert arriving), the
        // change comes inside the notch's spring, so outline and body move together.
        ZStack {
            outline.fill(.black)
            ZStack { line.id(id).transition(.lyricLine) }
                .opacity(textOpacity)
                .frame(width: maxWidth, height: height)
                // A soft-edged clip: while the outline catches up with a resize, text past its edge
                // fades out instead of being sliced.
                .mask(outline.fill(.black).blur(radius: 3))
        }
        .frame(width: maxWidth + 2 * Self.tabFlare, height: height)
        .animation(.smooth(duration: 0.36), value: id)
        .task(id: maxWidth) {
            guard let settled = settledMaxWidth else { settledMaxWidth = maxWidth; return }
            if settled != maxWidth {
                var hide = Transaction(); hide.disablesAnimations = true
                withTransaction(hide) { textOpacity = 0 }   // at once: the outline is already moving
                try? await Task.sleep(nanoseconds: 380_000_000)   // the notch spring has all but settled
                guard !Task.isCancelled else { return }
                settledMaxWidth = maxWidth   // re-lay out while hidden
            }
            // Also covers a resize undone before it settled (an alert dismissed straight away).
            withAnimation(.easeOut(duration: 0.22)) { textOpacity = 1 }
        }
    }

    @ViewBuilder private var line: some View {
        if text.isEmpty {
            Image(systemName: "music.note")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
        } else {
            Text(text)
                .font(.notch(Self.fontSize, .semibold))
                .foregroundStyle(highlight)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
                .frame(maxWidth: textMaxWidth)
                // Re-truncate at once when the width changes: the outline animates, the text never
                // shows a half-way cut with no ellipsis.
                .transaction { $0.animation = nil }
        }
    }

    /// The album accent, mixed toward white so it stays readable on black.
    private var highlight: Color {
        accent == .white ? .white.opacity(0.9)
            : Color(nsColor: NSColor(accent).blended(withFraction: 0.55, of: .white) ?? .white)
    }

    /// Width of `text` in the strip's font (SF Pro Rounded semibold), so the outline can hug it.
    static func measure(_ text: String) -> CGFloat {
        let base = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: fontSize) } ?? base
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}

/// A tab (flared into the wings above it) or a capsule, `width` wide and centered in its rect.
/// `width` is animatable, so the outline glides between lines without any relayout.
struct LyricsOutline: Shape {
    var width: CGFloat
    var style: DisplayConfig.LyricsStripStyle

    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let flare = NotchLayout.lyricsTabFlare
        let w = max(0, min(width, rect.width - 2 * flare))
        switch style {
        case .tab:
            let r = CGRect(x: rect.midX - w / 2 - flare, y: rect.minY, width: w + 2 * flare, height: rect.height)
            return NotchShape(topRadius: flare, bottomRadius: 11).path(in: r)
        case .pill:
            return Capsule().path(in: CGRect(x: rect.midX - w / 2, y: rect.minY, width: w, height: rect.height))
        }
    }
}

extension AnyTransition {
    /// A new lyric line: a short rise with a blur cross-fade, small enough to stay inside the outline.
    static var lyricLine: AnyTransition {
        .asymmetric(insertion: .modifier(active: LyricLineModifier(y: 5), identity: LyricLineModifier(y: 0)),
                    removal: .modifier(active: LyricLineModifier(y: -5), identity: LyricLineModifier(y: 0)))
    }
}

private struct LyricLineModifier: ViewModifier {
    var y: CGFloat
    func body(content: Content) -> some View {
        content
            .offset(y: y)
            .opacity(y == 0 ? 1 : 0)
            .blur(radius: y == 0 ? 0 : 3)
    }
}
