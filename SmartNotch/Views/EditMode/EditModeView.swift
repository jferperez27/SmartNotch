import AppKit
import SwiftUI

/// The whole edit-mode screen: a dimmed, blurred backdrop; every page of the notch at a large
/// size, jiggling; Add Widget and Done at the top; the widget gallery as a sheet from the bottom.
struct EditModeView: View {
    @ObservedObject var model: EditModeController
    let context: AppContext
    let screenSize: CGSize
    var scrollTo: String?
    @ObservedObject private var store: ConfigStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: EditModeController, context: AppContext, screenSize: CGSize, scrollTo: String?) {
        self.model = model
        self.context = context
        self.screenSize = screenSize
        self.scrollTo = scrollTo
        _store = ObservedObject(wrappedValue: context.configStore)
    }

    /// How much larger than in the notch the pages are drawn.
    private var scale: CGFloat { min(1.45, max(1.0, (screenSize.width - 260) / 740)) }

    var body: some View {
        ZStack {
            backdrop
            pages
                .opacity(model.shown ? 1 : 0)
                .scaleEffect(model.shown ? 1 : 0.9, anchor: .top)
                .offset(y: model.shown ? 0 : -40)
            if let d = model.drag, let item = model.draft.allItems.first(where: { $0.id == d.itemID }) {
                floating(item, d)
            }
            topBar
                .opacity(model.shown ? 1 : 0)
                .offset(y: model.shown ? 0 : -16)
            if model.galleryOpen {
                Color.black.opacity(0.35).ignoresSafeArea()
                    .onTapGesture { model.closeGallery() }
                    .transition(.opacity)
                WidgetGallery(model: model, store: store, env: context.widgetEnvironment)
                    .frame(width: min(940, screenSize.width - 120), height: min(screenSize.height * 0.74, 720))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let notice = model.notice {
                Text(notice).font(.system(size: 13, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(.black.opacity(0.85)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 40)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .coordinateSpace(name: "edit")
        .frame(width: screenSize.width, height: screenSize.height)
        .environment(\.colorScheme, .dark)
        .onPreferenceChange(EditRowFrames.self) { model.rowFrames = $0 }
        .onPreferenceChange(EditTileFrames.self) { model.tileFrames = $0 }
    }

    // MARK: Pieces

    private var backdrop: some View {
        ZStack {
            BackdropBlur()
            Color.black.opacity(0.32)
        }
        .ignoresSafeArea()
        .opacity(model.shown ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture { model.exit() }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { model.openGallery(for: nil) } label: {
                Label("Add Widget", systemImage: "plus")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 16).frame(height: 34)
                    .background(Capsule().fill(.white.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
            }
            .buttonStyle(PressScaleStyle())
            Spacer()
            Text("Drag widgets to rearrange them · Esc or click outside when done")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
            Spacer()
            Button { model.exit() } label: {
                Text("Done")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20).frame(height: 34)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(PressScaleStyle())
            .keyboardShortcut(.return, modifiers: [])
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 40)
        .padding(.top, 56)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var pages: some View {
        let visible = Set(WidgetCatalog.visiblePages(store.config).map(\.id))
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 34) {
                    ForEach(Array(model.draft.pages.enumerated()), id: \.element.id) { i, page in
                        EditPageRow(model: model, page: page, index: i, count: model.draft.pages.count,
                                    hidden: !visible.contains(page.id) && !page.items.isEmpty,
                                    extras: store.config.extras, env: context.widgetEnvironment, scale: scale,
                                    reduceMotion: reduceMotion)
                            .id(page.id)
                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                    Button { model.addPage(after: model.draft.pages.last?.id) } label: {
                        Label("Add Page", systemImage: "plus.rectangle.on.rectangle")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 18).frame(height: 36)
                            .background(Capsule().fill(.white.opacity(0.1)))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    }
                    .buttonStyle(PressScaleStyle())
                    .foregroundStyle(.white.opacity(0.85))
                    BesideTheNotch(store: store)
                        .frame(width: 740 * scale)
                        .padding(.top, 10)
                }
                .padding(.top, 138)
                .padding(.bottom, 80)
                .frame(maxWidth: .infinity)
            }
            .scrollDisabled(model.drag != nil)
            // Pages slide under the top bar softly instead of running into it.
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 96 / screenSize.height),
                                         .init(color: .black, location: 132 / screenSize.height), .init(color: .black, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .onAppear {
                if let scrollTo, scrollTo != model.draft.pages.first?.id { proxy.scrollTo(scrollTo, anchor: .center) }
            }
            .onChange(of: model.justAdded) { _, id in
                if id != nil, let page = model.galleryPage { withAnimation { proxy.scrollTo(page, anchor: .center) } }
            }
        }
    }

    /// The dragged tile, under the pointer, lifted.
    private func floating(_ item: WorkspaceItem, _ d: EditDrag) -> some View {
        let native = EditTile.nativeSize(item.size, height: WidgetCatalog.height(model.draft.page(model.draft.location(of: item.id).map { model.draft.pages[$0.page].id } ?? "")))
        return WidgetTileView(item: item, env: context.widgetEnvironment)
            .allowsHitTesting(false)
            .frame(width: native.width, height: native.height)
            .scaleEffect(d.size.width / native.width)
            .frame(width: d.size.width, height: d.size.height)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 16 * scale, style: .continuous))
            .scaleEffect(1.06)
            .shadow(color: .black.opacity(0.55), radius: 24, y: 14)
            .position(x: d.location.x - d.grab.width + d.size.width / 2, y: d.location.y - d.grab.height + d.size.height / 2)
            .allowsHitTesting(false)
            .transition(.identity)
    }
}

// MARK: - A page

struct EditPageRow: View {
    @ObservedObject var model: EditModeController
    let page: WorkspacePage
    let index: Int
    let count: Int
    let hidden: Bool
    let extras: DisplayConfig.Extras
    let env: WidgetEnvironment
    let scale: CGFloat
    let reduceMotion: Bool
    @State private var confirmDelete = false

    private var pageHeight: PageHeight { WidgetCatalog.height(page) }
    private var grid: TileGrid { TileGrid(width: 680 * scale) }
    private var height: CGFloat { EditTile.nativeSize(.small, height: pageHeight).height * scale }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ZStack(alignment: .topLeading) {
                UnevenRoundedRectangle(topLeadingRadius: 14 * scale, bottomLeadingRadius: 28 * scale,
                                       bottomTrailingRadius: 28 * scale, topTrailingRadius: 14 * scale, style: .continuous)
                    .fill(.black)
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: 14 * scale, bottomLeadingRadius: 28 * scale,
                                                    bottomTrailingRadius: 28 * scale, topTrailingRadius: 14 * scale, style: .continuous)
                        .strokeBorder(.white.opacity(0.08)))
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 16)
                HStack(spacing: TileGrid.gap * scale) {
                    ForEach(page.items) { item in
                        EditTile(model: model, item: item, available: WidgetCatalog.isAvailable(item.widget, in: extras),
                                 env: env, scale: scale, pageHeight: pageHeight, size: CGSize(width: tileWidth(item.size), height: height),
                                 reduceMotion: reduceMotion)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                    ForEach(0..<page.freeColumns, id: \.self) { i in
                        EmptySlot(first: i == 0) { model.openGallery(for: page.id) }
                            .frame(width: grid.columnWidth, height: height)
                    }
                }
                .padding(.horizontal, 30 * scale)
                .padding(.top, 14 * scale)
                .padding(.bottom, 18 * scale)
            }
            .frame(width: 740 * scale, height: height + 32 * scale)
            .background(GeometryReader { g in
                Color.clear.preference(key: EditRowFrames.self, value: [page.id: g.frame(in: .named("edit"))])
            })
            .opacity(hidden ? 0.55 : 1)
        }
        .confirmationDialog("Delete “\(page.title)”?", isPresented: $confirmDelete) {
            Button("Delete Page", role: .destructive) { model.edit { $0.removePage(page.id) } }
        } message: {
            Text("Its \(page.items.count) widget\(page.items.count == 1 ? "" : "s") will be removed from the notch.")
        }
    }

    /// Tile width on screen. Full-width tiles span the grid; others use the column math.
    private func tileWidth(_ size: TileSize) -> CGFloat { grid.width(of: size) }

    private var header: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(EditPageRow.symbols, id: \.self) { s in
                    Button { model.edit { $0.updatePage(page.id, symbol: s) } } label: { Image(systemName: s) }
                }
            } label: {
                Image(systemName: page.symbol).font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(.white.opacity(0.12)))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Page icon")
            TextField("Page name", text: Binding(get: { page.title }, set: { t in model.edit { $0.updatePage(page.id, title: t) } }))
                .textFieldStyle(.plain)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .frame(maxWidth: 260)
            if hidden {
                Label("Hidden: its features are off", systemImage: "eye.slash")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            Text("\(page.usedColumns) of \(Workspace.columns)")
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.4))
            Button { model.openGallery(for: page.id) } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .bold)).frame(width: 28, height: 28)
                    .background(Circle().fill(.white.opacity(0.12)))
            }
            .buttonStyle(PressScaleStyle()).help("Add a widget to this page")
            Menu {
                Button("Move Up", systemImage: "arrow.up") { model.edit { $0.movePage(page.id, to: index - 1) } }.disabled(index == 0)
                Button("Move Down", systemImage: "arrow.down") { model.edit { $0.movePage(page.id, to: index + 2) } }.disabled(index == count - 1)
                Button("Add Page Below", systemImage: "plus.rectangle") { model.addPage(after: page.id) }
                Divider()
                Button("Delete Page", systemImage: "trash", role: .destructive) {
                    if page.items.isEmpty { model.edit { $0.removePage(page.id) } } else { confirmDelete = true }
                }
                .disabled(count <= 1)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).frame(width: 28, height: 28)
                    .background(Circle().fill(.white.opacity(0.12)))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .foregroundStyle(.white)
        .frame(width: 740 * scale)
    }

    static let symbols = ["square.grid.2x2.fill", "house.fill", "music.note", "chart.xyaxis.line", "cpu", "sparkles",
                          "message.fill", "envelope.fill", "tray.full", "calendar", "timer", "camera", "star.fill",
                          "bolt.fill", "briefcase.fill", "gamecontroller.fill", "book.fill", "leaf.fill"]
}

/// An empty column: a dashed outline; the first one carries a +.
private struct EmptySlot: View {
    let first: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(hovering ? 0.3 : 0.13), style: StrokeStyle(lineWidth: 1.2, dash: [5, 5]))
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(hovering ? 0.06 : 0)))
                .overlay { if first { Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(0.5)) } }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Add a widget")
    }
}

// MARK: - A tile

struct EditTile: View {
    @ObservedObject var model: EditModeController
    let item: WorkspaceItem
    let available: Bool
    let env: WidgetEnvironment
    let scale: CGFloat
    let pageHeight: PageHeight
    let size: CGSize
    let reduceMotion: Bool
    @State private var hovering = false

    /// The tile's size in the notch itself.
    static func nativeSize(_ size: TileSize, height: PageHeight) -> CGSize {
        CGSize(width: TileGrid(width: 680).width(of: size), height: height.tiles)
    }

    private var descriptor: WidgetDescriptor? { WidgetCatalog.descriptor(item.widget) }
    private var dragging: Bool { model.drag?.itemID == item.id }

    var body: some View {
        let native = Self.nativeSize(item.size, height: pageHeight)
        WidgetTileView(item: item, env: env)
            .allowsHitTesting(false)
            .frame(width: native.width, height: native.height)
            .scaleEffect(scale)
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 16 * scale, style: .continuous))
            .opacity(available ? 1 : 0.35)
            .overlay {
                if !available {
                    VStack(spacing: 6) {
                        Text("\(descriptor?.title ?? item.widget.rawValue) is off").font(.system(size: 12, weight: .bold, design: .rounded))
                        if let f = descriptor?.feature {
                            Button("Turn On") { model.store.edit { $0.extras[keyPath: f] = true } }.controlSize(.small)
                        }
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
            .overlay(alignment: .bottom) {
                if hovering, model.drag == nil, let d = descriptor, d.sizes.count > 1 { sizeMenu(d) }
            }
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) { removeBadge }
            .modifier(Jiggle(on: !reduceMotion && model.drag?.itemID != item.id, width: size.width, seed: item.id))
            .scaleEffect(model.justAdded == item.id ? 1.04 : 1)
            .opacity(dragging ? 0.001 : 1)   // the lifted copy is drawn by EditModeView
            .background(GeometryReader { g in
                Color.clear.preference(key: EditTileFrames.self, value: [item.id: g.frame(in: .named("edit"))])
            })
            .onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("edit"))
                .onChanged { v in
                    if model.drag == nil {
                        let f = model.tileFrames[item.id] ?? CGRect(origin: v.startLocation, size: size)
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                            model.drag = EditDrag(itemID: item.id, location: v.location,
                                                  grab: CGSize(width: v.startLocation.x - f.minX, height: v.startLocation.y - f.minY),
                                                  size: f.size)
                        }
                    }
                    model.dragMoved(to: v.location)
                }
                .onEnded { _ in model.dragEnded() })
            .contextMenu {
                if let d = descriptor, d.sizes.count > 1 {
                    Picker("Size", selection: Binding(get: { item.size }, set: { model.resize(item.id, to: $0) })) {
                        ForEach(d.sizes) { Text($0.title).tag($0) }
                    }
                }
                Button("Remove Widget", systemImage: "minus.circle", role: .destructive) { model.remove(item.id) }
            }
            .help(descriptor?.title ?? "")
    }

    private var removeBadge: some View {
        Button { model.remove(item.id) } label: {
            Image(systemName: "minus")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color(white: 0.32)))
                .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        }
        .buttonStyle(PressScaleStyle())
        .offset(x: -9, y: -9)
        .opacity(dragging ? 0 : 1)
        .help("Remove \(descriptor?.title ?? "widget")")
    }

    private func sizeMenu(_ d: WidgetDescriptor) -> some View {
        HStack(spacing: 2) {
            ForEach(d.sizes) { s in
                Button { model.resize(item.id, to: s) } label: {
                    Text(s.short)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(s == item.size ? .black : .white.opacity(0.8))
                        .frame(minWidth: 26).frame(height: 22)
                        .background(Capsule().fill(s == item.size ? Color.white : .clear))
                }
                .buttonStyle(.plain)
                .help(s.title)
            }
        }
        .padding(3)
        .background(Capsule().fill(.black.opacity(0.8)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
        .padding(.bottom, 10)
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }
}

extension TileSize {
    var short: String {
        switch self {
        case .small: return "S"
        case .medium: return "M"
        case .large: return "L"
        case .full: return "Full"
        }
    }
}

/// The home-screen wiggle: a small rotation back and forth, each tile slightly out of step.
/// Wide tiles turn less, so their ends move about as much as a small tile's.
struct Jiggle: ViewModifier {
    let on: Bool
    let width: CGFloat
    let seed: String
    @State private var phase = false

    private var hash: Double { Double(abs(seed.hashValue % 1000)) / 1000 }
    private var degrees: Double { min(1.4, max(0.25, 1.5 * 150 / Double(width))) }

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(on ? (phase ? degrees : -degrees) : 0))
            .offset(y: on ? (phase ? 0.6 : -0.6) : 0)
            .onAppear { if on { start() } }
            .onChange(of: on) { _, now in
                if now { start() } else { withAnimation(.easeOut(duration: 0.15)) { phase = false } }
            }
    }

    private func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + hash * 0.12) {
            withAnimation(.easeInOut(duration: 0.12 + hash * 0.04).repeatForever(autoreverses: true)) { phase = true }
        }
    }
}

// MARK: - Beside the notch (the collapsed slots)

private struct BesideTheNotch: View {
    @ObservedObject var store: ConfigStore
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Beside the notch").font(.system(size: 15, weight: .semibold, design: .rounded))
            Text("What shows next to the camera while the notch is closed, and when you point at it.")
                .font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.5))
            HStack(spacing: 12) {
                slot("Left", \.slots.leftWing)
                slot("On hover", \.slots.peek)
                slot("Right", \.slots.rightWing)
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private func slot(_ title: String, _ path: WritableKeyPath<DisplayConfig, WidgetKind>) -> some View {
        let kind = store.config[keyPath: path]
        return Menu {
            ForEach(WidgetKind.allCases) { w in
                Button { store.edit { $0[keyPath: path] = w } } label: { Label(w.title, systemImage: w.symbol) }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: kind.symbol).font(.system(size: 14, weight: .semibold)).frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.1)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.45))
                    Text(kind.title).font(.system(size: 13, weight: .semibold, design: .rounded))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.35)))
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Plumbing

struct EditRowFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

struct EditTileFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// The desktop behind, blurred.
struct BackdropBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .fullScreenUI
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
