import SwiftUI

struct ArtworkView: View {
    let image: NSImage?
    var size: CGFloat
    var cornerRadius: CGFloat
    var isPlaying: Bool = true
    var accent: Color = .white

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
                    .id(image.hashValue)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.05)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.35)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .animation(.easeInOut(duration: 0.35), value: image?.hashValue)   // crossfade on track change
        .shadow(color: accent.opacity(isPlaying ? 0.35 : 0), radius: size * 0.25)
        .scaleEffect(isPlaying ? 1 : 0.9)                                  // subtle shrink on pause
        .animation(NotchMotion.spring, value: isPlaying)
    }
}
