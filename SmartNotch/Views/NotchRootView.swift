import SwiftUI

struct NotchRootView: View {
    @ObservedObject var model: NotchViewModel
    /// The real panel sits flush with the screen edge; previews inside normal windows must not
    /// extend under the title bar.
    var ignoresSafeArea = true

    var body: some View {
        let size = model.frameSize
        let shape = NotchShape(topRadius: model.topRadius, bottomRadius: model.bottomRadius)
        let lift = model.shapePhase == .expanded ? 1.0 : (model.shapePhase == .peek ? 0.5 : 0.0)

        ZStack(alignment: .top) {
            if let dawn = model.dawnGlow {
                shape.stroke(dawn, lineWidth: 12).blur(radius: 7)
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            if let glow = model.alertGlow {
                AlertGlowRing(glow: glow, shape: shape, layer: .bloom)
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
            shape
                .fill(Color.black)
                .shadow(color: .black.opacity(0.45 * lift), radius: 14, y: 6)
            if model.shapePhase >= .peek, !(model.hidesAccentGlow && model.shapePhase == .expanded) {
                AccentGlow(color: model.alertGlow.map { $0.urgency.tint } ?? model.accentColor, active: model.shapePhase >= .peek)
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                    .clipShape(shape)
            }

            ZStack(alignment: .top) {
                switch model.contentPhase {
                case .idle:
                    Color.clear
                case .wings:
                    model.content.wings(model.layout).transition(.notchReveal)
                case .peek:
                    model.content.peek(model.layout).transition(.notchReveal)
                case .expanded:
                    model.content.expanded(model.layout).transition(.notchReveal)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            if let glow = model.alertGlow {
                AlertGlowRing(glow: glow, shape: shape, layer: .edge)
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
        }
        .aimed(model.aimed && model.shapePhase < .expanded, shape)
        .animation(.easeInOut(duration: 0.4), value: model.alertGlow)
        .animation(.easeOut(duration: 0.35), value: model.dawnGlow)
        .frame(width: size.width, height: size.height)
        .dropDestination(for: URL.self) { urls, _ in
            model.fileDrop?.perform(urls.filter(\.isFileURL)) ?? false
        } isTargeted: { model.fileDrop?.targeted($0) }
        .offset(x: model.xOffset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            if model.contentPhase == .expanded, model.layout.dockHeight > 0 {
                model.content.dock(model.layout)
                    .frame(height: model.layout.dockHeight)
                    .padding(.top, size.height + model.layout.dockGap)
                    .transition(.dockReveal)
            }
        }
        .overlay(alignment: .top) {
            // Centered under the wings' body, which shifts when they're lopsided (an agent alert is
            // 58 pt left, 160 pt right). Following it keeps a tab on the body's flat bottom edge.
            if model.contentPhase == .wings, model.shapePhase == .wings, model.layout.lyricsStrip > 0 {
                let l = model.layout
                model.content.lyrics(l)
                    .padding(.top, l.notch.height + (l.lyricsStyle == .pill ? NotchLayout.lyricsPillGap : 0))
                    .offset(x: model.xOffset)
                    .transition(.dockReveal)
            }
        }
        .ignoresSafeArea(edges: ignoresSafeArea ? .all : [])
    }
}

/// Supplies the per-phase content so the root view stays free of provider wiring.
struct NotchContentFactory {
    var wings: (NotchLayout) -> AnyView
    var peek: (NotchLayout) -> AnyView
    var expanded: (NotchLayout) -> AnyView
    /// The floating tab dock under the expanded notch (shown when `layout.dockHeight > 0`).
    var dock: (NotchLayout) -> AnyView = { _ in AnyView(EmptyView()) }
    /// The current lyric under the collapsed wings (shown when `layout.lyricsStrip > 0`).
    var lyrics: (NotchLayout) -> AnyView = { _ in AnyView(EmptyView()) }
}

extension NotchContentFactory {
    static let empty = NotchContentFactory(wings: { _ in AnyView(EmptyView()) },
                                           peek: { _ in AnyView(EmptyView()) },
                                           expanded: { _ in AnyView(EmptyView()) })
}

/// The dock arrives a beat after the panel and drops in from the notch.
extension AnyTransition {
    static var dockReveal: AnyTransition {
        .modifier(active: DockModifier(amount: 1), identity: DockModifier(amount: 0))
    }
}

private struct DockModifier: ViewModifier {
    var amount: CGFloat
    func body(content: Content) -> some View {
        content
            .opacity(1 - amount)
            .blur(radius: 4 * amount)
            .scaleEffect(1 - 0.12 * amount, anchor: .top)
            .offset(y: -14 * amount)
    }
}
