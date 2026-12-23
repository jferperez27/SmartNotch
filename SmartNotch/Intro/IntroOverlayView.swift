import SwiftUI

/// What hangs below the notch: the introduction's caption, its goodbye, or a tip.
struct IntroOverlayView: View {
    @ObservedObject var model: IntroController
    /// Space around the caption for its shadow.
    static let margin: CGFloat = 26
    /// Between the notch (or its dock) and the caption.
    static let gap: CGFloat = 14

    var body: some View {
        Group {
            switch model.showing {
            case .caption: IntroCaption(model: model)
            case .farewell:
                IntroCaptionBox(glyph: .done, title: IntroCopy.skippedTitle) { IntroBody(IntroCopy.skippedBody) } footer: { EmptyView() }
            case .tip(let tip): IntroTipView(tip: tip, close: model.dismissTip)
            case nil: Color.clear.frame(width: 1, height: 1)
            }
        }
        .padding(Self.margin)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { model.resized($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

/// A picture of the gesture beside what to do, and a footer: how far along, and the ways on.
struct IntroCaptionBox<Content: View, Footer: View>: View {
    let glyph: IntroGlyph.Kind
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                IntroGlyph(kind: glyph)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.notch(16, .semibold)).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    content
                }
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            }
            footer
        }
        .padding(EdgeInsets(top: 15, leading: 15, bottom: 13, trailing: 18))
        .frame(width: 430)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.black)
            .shadow(color: .black.opacity(0.4), radius: 14, y: 6))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
    }
}

struct IntroBody: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.notch(13, .regular)).foregroundStyle(.white.opacity(0.68)).fixedSize(horizontal: false, vertical: true)
    }
}

private struct IntroCaption: View {
    @ObservedObject var model: IntroController
    @FocusState private var naming: Bool
    @State private var opensAtLogin = LaunchAtLogin.isEnabled
    @State private var loginError: String?

    var body: some View {
        if let flow = model.flow {
            let step = flow.step, stage = flow.stage
            IntroCaptionBox(glyph: stage == .succeeded ? .done : IntroGlyph.Kind(step), title: IntroCopy.title(step, stage, model.facts)) {
                if step == .name {
                    nameField
                } else {
                    let text = IntroCopy.body(step, stage, model.facts)
                    if !text.isEmpty { IntroBody(text) }
                }
                if step == .done { loginToggle }
            } footer: { footer(flow) }
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("", text: $model.typedName, prompt: Text("Your name").foregroundStyle(.white.opacity(0.35)))
                .textFieldStyle(.plain).font(.notch(14, .medium))
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.1)))
                .focused($naming)
                .onSubmit(model.next)
                .onAppear { naming = true }
                .accessibilityLabel("Your name")
            IntroBody(GreetingName.preview(typed: model.typedName, at: Date()))
        }
        .padding(.top, 5)
    }

    private var loginToggle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { opensAtLogin }, set: { on in
                loginError = LaunchAtLogin.set(on)
                opensAtLogin = LaunchAtLogin.isEnabled || LaunchAtLogin.needsApproval
            })) { Text("Open SmartNotch when I log in").font(.notch(13)) }
            .toggleStyle(IntroSwitch())
            if let loginError { Text(loginError).font(.notch(11)).foregroundStyle(StatTone.warn).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.top, 8)
    }

    private func footer(_ flow: IntroFlow) -> some View {
        let waiting = flow.step.isGesture && flow.stage != .succeeded
        return HStack(spacing: 14) {
            HStack(spacing: 4) {
                ForEach(flow.steps.indices, id: \.self) { i in
                    UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3, style: .continuous)
                        .fill(.white.opacity(i <= flow.index ? 0.9 : 0.2)).frame(width: 13, height: 5)
                }
            }
            .accessibilityElement().accessibilityLabel("Step \(flow.index + 1) of \(flow.steps.count)")
            Spacer(minLength: 0)
            if !flow.isFirst, flow.stage != .succeeded { quiet("Back", model.back) }
            if waiting, flow.stage == .waiting { quiet("Do It for Me", model.doItForMe) }
            if !flow.isLast, flow.stage != .succeeded { quiet(IntroCopy.skipTitle(flow.step), model.skip) }
            if !waiting {
                Button(action: model.next) {
                    Text(IntroCopy.nextTitle(flow.step)).font(.notch(12.5, .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        .frame(minHeight: 28)
    }

    private func quiet(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.notch(12, .semibold)).foregroundStyle(.white.opacity(0.6)).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// A small switch that stays the same black and green whatever the system accent is.
struct IntroSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 8) {
                Capsule().fill(configuration.isOn ? StatTone.good : Color.white.opacity(0.2)).frame(width: 32, height: 19)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(.white).padding(2) }
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A short note below the notch, with a point towards it.
struct IntroTipView: View {
    let tip: IntroTip
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(tip.title).font(.notch(14.5, .semibold)).padding(.trailing, 20)
            IntroBody(tip.body)
        }
        .padding(EdgeInsets(top: 13, leading: 16, bottom: 14, trailing: 16))
        .frame(width: 300, alignment: .leading)
        .background {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).frame(width: 14, height: 14).rotationEffect(.degrees(45)).offset(y: -6)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
            }
            .foregroundStyle(.black)
            .compositingGroup()
            .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.55))
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle()).padding(8).accessibilityLabel("Close tip")
        }
    }
}

/// A ring of light around the thing to click. It breathes, drawn once and faded by Core Animation.
struct AimRing<S: Shape>: View {
    let shape: S
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static var bleed: CGFloat { 14 }

    var body: some View {
        Group {
            if reduceMotion { ring } else {
                LoopingView(motion: .sampled(duration: 1.5) { .init(opacity: 0.65 + 0.35 * cos($0 * 2 * .pi)) }) { ring }
            }
        }
        .padding(-Self.bleed)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .transition(.opacity)
    }

    private var ring: some View {
        ZStack {
            shape.stroke(.white.opacity(0.7), lineWidth: 5).blur(radius: 5)
            shape.stroke(.white, lineWidth: 2)
        }
        .padding(Self.bleed)
    }
}

extension View {
    @ViewBuilder func aimed<S: Shape>(_ on: Bool, _ shape: S) -> some View {
        overlay { if on { AimRing(shape: shape) } }
    }
}

/// "Add to your notch": three things worth switching on, inside the notch itself.
struct IntroAddCard: View {
    @ObservedObject var intro: IntroController

    var body: some View {
        HStack(spacing: 10) {
            card(.calendar, "calendar", "Calendar", "Your next meeting, with a Join button.")
            card(.weather, "cloud.sun.fill", "Weather", "Rain on its way, and severe weather alerts.")
            card(.airPods, "airpodspro", "AirPods", "Know the moment they connect.")
        }
    }

    private func card(_ extra: IntroExtra, _ symbol: String, _ title: String, _ detail: String) -> some View {
        let no = intro.denied.contains(extra)
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium)).frame(height: 24)
                Spacer()
                Toggle(isOn: Binding(get: { intro.isOn(extra) }, set: { intro.set(extra, on: $0) })) {
                    EmptyView()
                }
                .toggleStyle(IntroSwitch()).accessibilityLabel(title)
            }
            Spacer(minLength: 4)
            Text(title).font(.notch(13.5, .semibold))
            Text(no ? "macOS said no. You can change that in System Settings." : detail)
                .font(.notch(11.5, .regular)).foregroundStyle(no ? AnyShapeStyle(StatTone.warn) : AnyShapeStyle(.white.opacity(0.6)))
                .lineLimit(2, reservesSpace: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.07)))
    }
}
