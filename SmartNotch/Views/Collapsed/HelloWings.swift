import SwiftUI

/// The quiet hello: a sun, moon or ring rolls out from behind the camera, the greeting slides out
/// the other side, then swaps for one useful fact. See `HelloTimeline` for the choreography.
struct HelloWings: View {
    let hello: ArrivalHello
    let layout: NotchLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color { hello.welcomeBack ? GreetingColors.ring : hello.night ? GreetingColors.moon : GreetingColors.sun }

    var body: some View {
        // The notch's own hello has already moved; with Reduce Motion it hasn't, and the eyes just appear.
        OneShotTimeline(duration: HelloTimeline.settled, skip: hello.awake ? !reduceMotion : reduceMotion) { t in
            HStack(spacing: 0) {
                leftWing(t)
                Spacer(minLength: layout.notch.width)
                rightWing(t)
            }
            .frame(height: layout.notch.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([hello.greeting, hello.fact].compactMap { $0 }.joined(separator: ". "))
    }

    private func leftWing(_ t: Double) -> some View {
        let roll = HelloTimeline.roll(t), swap = Ease.clamp(HelloTimeline.swap(t)), ring = HelloTimeline.ring(t)
        let hidden = Double(layout.leftWing - WingsContainer.edgeInset)   // tucked behind the camera
        let swapsAway = hello.welcomeBack && !hello.missed.isEmpty
        return ZStack(alignment: .leading) {
            if hello.awake {
                Canvas { g, size in
                    var face = WakeUpTimeline.quietFace(t)
                    face.at = CGPoint(x: size.width / 2, y: size.height / 2)
                    NotchFace.draw(g, face)
                }
                .frame(width: NotchFace.wingWidth, height: layout.notch.height)
            } else {
                emblem(ring: ring)
                    .frame(width: ArrivalHello.emblem, height: ArrivalHello.emblem)
                    .rotationEffect(.degrees(300 * (1 - roll)))
                    .offset(x: hidden * (1 - roll))
            }
            Group {
                if hello.welcomeBack {
                    Text(ArrivalLogic.durationText(hello.away * ring))
                        .opacity(Ease.ramp(t, 0.4, 0.7) * (swapsAway ? 1 - swap : 1))
                    ForEach(Array(hello.missed.enumerated()), id: \.offset) { i, kind in
                        let k = HelloTimeline.dot(i, t)
                        MissedBadge(kind: kind, size: 15).scaleEffect(max(0.01, k)).opacity(Ease.clamp(k))
                            .offset(x: CGFloat(i) * 18)
                    }
                } else if let detail = hello.detail {
                    Text(detail).opacity(swap).offset(y: 8 * (1 - swap))
                }
            }
            .font(.notchDigits(11, .semibold)).foregroundStyle(tint).lineLimit(1).fixedSize()
            .offset(x: ArrivalHello.emblem + 8)
            Text("⌘").font(.notch(10, .bold)).foregroundStyle(.white.opacity(0.75))
                .frame(width: 18, height: 16)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.white.opacity(0.16)))
                .opacity(hello.offersMore ? HelloTimeline.hint(t) : 0)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 8)
        }
        .padding(.leading, WingsContainer.edgeInset)
        .frame(width: layout.leftWing, height: layout.notch.height, alignment: .leading)
        .clipped()
    }

    private func rightWing(_ t: Double) -> some View {
        let swap = hello.fact == nil ? 0 : HelloTimeline.swap(t), k = Ease.clamp(swap)
        return ZStack(alignment: .trailing) {
            Text(hello.greeting)
                .offset(x: hello.awake ? 0 : -Double(layout.rightWing) * (1 - HelloTimeline.greeting(t)), y: -14 * swap)
                .opacity(hello.awake ? Ease.ramp(t, 0.2, 0.7) : 1 - k)
            if let fact = hello.fact { Text(fact).offset(y: 14 * (1 - swap)).opacity(k) }
        }
        .font(.notch(11, .semibold)).foregroundStyle(.white).lineLimit(1)
        .padding(.trailing, WingsContainer.edgeInset)
        .frame(width: layout.rightWing, height: layout.notch.height, alignment: .trailing)
        .clipped()
    }

    @ViewBuilder private func emblem(ring: Double) -> some View {
        if hello.welcomeBack {
            ZStack {
                Circle().stroke(.white.opacity(0.22), lineWidth: 2)
                Circle().trim(from: 0, to: ring).stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(2)
        } else {
            Image(systemName: hello.night ? "moon.fill" : "sun.max.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
        }
    }
}

/// A kind of missed thing as a filled circle with a dark glyph. Nil kind: a mix.
struct MissedBadge: View {
    let kind: RecapItem.Kind?
    let size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(kind?.tint ?? GreetingColors.moon)
            Image(systemName: kind?.symbol ?? "tray.full.fill").font(.system(size: size * 0.48, weight: .bold)).foregroundStyle(.black.opacity(0.85))
        }
        .frame(width: size, height: size)
    }
}

extension RecapItem.Kind {
    var symbol: String {
        switch self {
        case .messages: return "message.fill"
        case .mail: return "envelope.fill"
        case .agentDone: return "checkmark"
        case .agentWaiting: return "hand.raised.fill"
        case .agentFailed: return "xmark"
        case .weather: return "exclamationmark.triangle.fill"
        }
    }
    var tint: Color {
        switch self {
        case .messages: return StatTone.good
        case .mail: return GreetingColors.event
        case .agentDone: return GreetingColors.moon
        case .agentWaiting: return StatTone.warn
        case .agentFailed: return StatTone.bad
        case .weather: return StatTone.orange
        }
    }
}
