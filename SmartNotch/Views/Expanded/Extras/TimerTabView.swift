import SwiftUI

struct TimerTabView: View {
    @ObservedObject var timer: TimerService

    var body: some View {
        HStack(spacing: 22) {
            TimelineView(.animation(minimumInterval: 0.25, paused: !timer.isRunning)) { ctx in
                ZStack {
                    ProgressRing(progress: timer.isActive ? timer.progress(at: ctx.date) : 0,
                                 color: timer.state.stage == .focus ? .white : StatTone.good, lineWidth: 6)
                    VStack(spacing: 0) {
                        Text(TimeFormat.clock(timer.isActive ? timer.remaining(at: ctx.date).rounded(.up) : 25 * 60))
                            .font(.notchDigits(20, .bold))
                            .foregroundStyle(timer.isActive ? .white : .white.opacity(0.4))
                        if timer.state.mode == .pomodoro {
                            Text(timer.state.stage.title.uppercased()).font(.notch(7.5, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.5))
                        }
                    }
                }
            }
            .frame(width: 92, height: 92)

            if timer.isActive { active } else { presets }
        }
        .frame(maxWidth: .infinity)
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("START A TIMER").font(.notch(8, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
            HStack(spacing: 6) {
                ForEach([5, 10, 15, 30, 45], id: \.self) { m in
                    chip("\(m)m") { timer.startCountdown(TimeInterval(m * 60)) }
                }
            }
            chip("Pomodoro 25 / 5", symbol: "brain.head.profile") { timer.startPomodoro() }
        }
    }

    private var active: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(timer.state.mode == .pomodoro
                 ? "\(timer.state.stage.title) · \(timer.state.completedFocusSessions) done"
                 : "Countdown").font(.notch(12, .semibold))
            HStack(spacing: 8) {
                chip(timer.isRunning ? "Pause" : "Resume", symbol: timer.isRunning ? "pause.fill" : "play.fill") {
                    timer.isRunning ? timer.pause() : timer.resume()
                }
                chip("Reset", symbol: "xmark") { timer.reset() }
            }
        }
    }

    private func chip(_ title: String, symbol: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
                Text(title).font(.notch(11, .semibold))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(.white.opacity(0.12)))
        }
        .buttonStyle(PressScaleStyle())
    }
}
