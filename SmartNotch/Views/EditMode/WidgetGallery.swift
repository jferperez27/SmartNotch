import SwiftUI

/// The widget gallery: a sheet from the bottom of edit mode with every widget, live previews,
/// a size choice, and Add. Adds to the page it was opened for (or wherever there's room).
struct WidgetGallery: View {
    @ObservedObject var model: EditModeController
    @ObservedObject var store: ConfigStore
    let env: WidgetEnvironment
    @State private var search = ""

    private var target: WorkspacePage? { model.galleryPage.flatMap { model.draft.page($0) } }

    private func matches(_ d: WidgetDescriptor) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || d.title.localizedCaseInsensitiveContains(q) || d.summary.localizedCaseInsensitiveContains(q)
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(.white.opacity(0.25)).frame(width: 40, height: 5).padding(.top, 10)
            header.padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(WidgetDescriptor.Category.allCases) { cat in
                        let items = WidgetCatalog.all.filter { $0.category == cat && matches($0) }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(cat.title).font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.55))
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 268), spacing: 16)], alignment: .leading, spacing: 16) {
                                    ForEach(items) { d in
                                        GalleryCard(descriptor: d, env: env,
                                                    onPage: target?.contains(d.id) == true,
                                                    available: WidgetCatalog.isAvailable(d.id, in: store.config.extras),
                                                    add: { size in model.add(d.id, size: size) })
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
        }
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color(white: 0.11).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(.white.opacity(0.1)))
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(0.6), radius: 40, y: 10)
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Widgets").font(.system(size: 26, weight: .bold, design: .rounded))
                Menu {
                    ForEach(model.draft.pages) { p in
                        Button { model.galleryPage = p.id } label: {
                            Label(p.title.isEmpty ? "Untitled" : p.title, systemImage: p.id == target?.id ? "checkmark" : p.symbol)
                        }
                    }
                } label: {
                    Text("Adding to ").foregroundStyle(.white.opacity(0.5)) + Text(target?.title ?? "the first page with room").fontWeight(.semibold)
                        + Text("  ▾").foregroundStyle(.white.opacity(0.5))
                }
                .font(.system(size: 12, design: .rounded))
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField("Search Widgets", text: $search).textFieldStyle(.plain)
            }
            .font(.system(size: 13, design: .rounded))
            .padding(.horizontal, 12).frame(width: 240, height: 32)
            .background(Capsule().fill(.white.opacity(0.09)))
            Button { model.closeGallery() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30)
                    .background(Circle().fill(.white.opacity(0.12)))
            }
            .buttonStyle(PressScaleStyle())
            .help("Close (Esc)")
        }
    }
}

private struct GalleryCard: View {
    let descriptor: WidgetDescriptor
    let env: WidgetEnvironment
    let onPage: Bool
    let available: Bool
    let add: (TileSize) -> Void
    @State private var size: TileSize?
    @State private var hovering = false

    private var chosen: TileSize { size ?? descriptor.defaultSize }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            preview
                .frame(height: 118)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.black))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(alignment: .firstTextBaseline) {
                Text(descriptor.title).font(.system(size: 14, weight: .semibold, design: .rounded))
                if onPage {
                    Text("On this page").font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(.white.opacity(0.15)))
                }
                Spacer()
            }
            Text(descriptor.summary).font(.system(size: 11.5, design: .rounded)).foregroundStyle(.white.opacity(0.55))
                .lineLimit(2, reservesSpace: true)
            HStack(spacing: 8) {
                if descriptor.sizes.count > 1 {
                    HStack(spacing: 2) {
                        ForEach(descriptor.sizes) { s in
                            Button { withAnimation(.snappy) { size = s } } label: {
                                Text(s.short).font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(s == chosen ? .black : .white.opacity(0.75))
                                    .frame(minWidth: 26).frame(height: 22)
                                    .background(Capsule().fill(s == chosen ? Color.white : .clear))
                            }
                            .buttonStyle(.plain).help(s.title)
                        }
                    }
                    .padding(3)
                    .background(Capsule().fill(.white.opacity(0.08)))
                }
                Spacer()
                Button { add(chosen) } label: {
                    Label(available ? "Add" : "Turn On & Add", systemImage: "plus")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(hovering ? 0.09 : 0.06)))
        .onHover { hovering = $0 }
    }

    /// The widget itself at the chosen size, shrunk to fit (or its icon while its feature is off).
    @ViewBuilder private var preview: some View {
        if available {
            GeometryReader { g in
                let native = EditTile.nativeSize(chosen, height: WidgetCatalog.height(descriptor.id, size: chosen))
                let s = min((g.size.width - 16) / native.width, (g.size.height - 16) / native.height, 1)
                WidgetTileView(item: WorkspaceItem(id: "gallery-\(descriptor.id.rawValue)", widget: descriptor.id, size: chosen), env: env)
                    .allowsHitTesting(false)
                    .frame(width: native.width, height: native.height)
                    .scaleEffect(s)
                    .frame(width: g.size.width, height: g.size.height)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: descriptor.symbol).font(.system(size: 30, weight: .medium))
                Text("Off").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.45))
            }
            .foregroundStyle(.white.opacity(0.7))
        }
    }
}
