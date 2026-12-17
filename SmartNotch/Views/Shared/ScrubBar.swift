import SwiftUI

/// Progress bar the user can drag. While dragging it shows the drag position; the seek is
/// committed once on release.
struct ScrubBar: View {
    var progress: Double
    var accent: Color
    var onSeek: (Double) -> Void

    @State private var dragProgress: Double?
    @State private var hovering = false

    var body: some View {
        GeometryReader { geo in
            let shown = dragProgress ?? progress
            let thick: CGFloat = (dragProgress != nil || hovering) ? 7 : 4
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule().fill(accent).frame(width: max(thick, geo.size.width * shown))
            }
            .frame(height: thick)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in dragProgress = min(1, max(0, v.location.x / max(1, geo.size.width))) }
                .onEnded { v in
                    onSeek(min(1, max(0, v.location.x / max(1, geo.size.width))))
                    dragProgress = nil
                })
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: thick)
        }
        .frame(height: 14)
    }
}
