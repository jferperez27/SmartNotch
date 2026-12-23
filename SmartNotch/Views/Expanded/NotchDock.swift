import SwiftUI

/// Floating page bar under the expanded notch: pages on the left (the selected one grows to show its
/// name), then the lock and settings. Same pure black as the notch so it reads as one object.
struct NotchDock: View {
    @ObservedObject var model: ExpandedModel
    @ObservedObject var lock: NotchLockState
    let display: CGDirectDisplayID
    var openSettings: () -> Void = {}
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 4) {
            ForEach(model.pages) { page in
                let selected = model.currentPage?.id == page.id
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { model.select(page.id) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: page.symbol).font(.system(size: 11.5, weight: .semibold))
                        if selected {
                            Text(page.title).font(.notch(11.5, .semibold)).lineLimit(1).fixedSize()
                                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                        }
                    }
                    .foregroundStyle(.white.opacity(selected ? 1 : 0.45))
                    .padding(.horizontal, selected ? 11 : 8)
                    .frame(height: 26)
                    .background {
                        if selected {
                            Capsule().fill(.white.opacity(0.14))
                                .matchedGeometryEffect(id: "selected", in: selection)
                        }
                    }
                    .aimed(model.aims(at: page), Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .help(page.title)
            }

            Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 16).padding(.horizontal, 4)

            LockButton(lock: lock, display: display).aimed(model.introAim == .lock, Capsule())

            Button(action: openSettings) {
                Image(systemName: "gearshape.fill").font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(width: 28, height: 26)
                    .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .help("Settings")
        }
        .padding(.horizontal, 6)
        .frame(maxHeight: .infinity)
        .background(Capsule().fill(.black).shadow(color: .black.opacity(0.35), radius: 10, y: 4))
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
    }
}

/// Locks the expanded view open: it stays until you unlock it, even when the cursor leaves.
struct LockButton: View {
    @ObservedObject var lock: NotchLockState
    let display: CGDirectDisplayID

    var body: some View {
        let locked = lock.isLocked(display)
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { lock.toggle(display) }
        } label: {
            Image(systemName: locked ? "lock.fill" : "lock.open")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(locked ? .black : .white.opacity(0.45))
                .frame(width: 28, height: 26)
                .background(Capsule().fill(locked ? Color.white : .clear))
                .contentTransition(.symbolEffect(.replace))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .help(locked ? "Unlock: let the notch close when you move away"
                     : lock.scope == .allDisplays ? "Lock open on every display" : "Lock open on this display")
    }
}
