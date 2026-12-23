import SwiftUI

/// Draws `content` for each frame of a sequence that plays once, then stops asking for frames.
/// With `skip` (Reduce Motion, or already seen) it goes straight to the end.
struct OneShotTimeline<Content: View>: View {
    let duration: Double
    var skip = false
    @ViewBuilder let content: (Double) -> Content
    @State private var start = Date()
    @State private var done = false

    var body: some View {
        TimelineView(.animation(paused: done || skip)) { ctx in
            content(done || skip ? duration : min(duration, max(0, ctx.date.timeIntervalSince(start))))
        }
        .task {
            guard !skip else { return }
            start = Date()
            try? await Task.sleep(nanoseconds: UInt64((duration + 0.1) * 1_000_000_000))
            if !Task.isCancelled { done = true }
        }
    }
}
