import SwiftUI
import UniformTypeIdentifiers

struct ShelfTabView: View {
    @ObservedObject var shelf: ShelfStore

    var body: some View {
        HStack(spacing: 12) {
            if shelf.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 22, weight: .semibold))
                    Text("Drop files here").font(.notch(12, .medium))
                    Text("Drag them back out to any app").font(.notch(10)).foregroundStyle(.white.opacity(0.35))
                }
                .foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.items) { item in ShelfTile(item: item, shelf: shelf) }
                    }
                    .padding(.vertical, 4)
                }
                VStack(spacing: 8) {
                    Button { airDrop() } label: { Label("AirDrop", systemImage: "airplayaudio").labelStyle(.iconOnly) }
                        .help("Share all with AirDrop")
                    Button { shelf.clear() } label: { Label("Clear", systemImage: "trash").labelStyle(.iconOnly) }
                        .help("Remove all")
                }
                .buttonStyle(PressScaleStyle())
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private func airDrop() {
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: shelf.urls)
    }
}

struct ShelfTile: View {
    let item: ShelfItem
    @ObservedObject var shelf: ShelfStore
    @State private var hovering = false

    var body: some View {
        let url = shelf.url(for: item)
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                ShelfThumbnail(url: url, size: 44)
                if hovering {
                    Button { shelf.remove(item) } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.7))
                    }
                    .buttonStyle(.plain).offset(x: 6, y: -6)
                }
            }
            Text(item.name).font(.notch(9)).lineLimit(2).multilineTextAlignment(.center)
                .frame(width: 64).foregroundStyle(.white.opacity(0.8))
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hovering ? 0.1 : 0.05)))
        .onHover { hovering = $0 }
        // Drag back out to Finder or any app: the provider hands over the real file.
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
    }
}
