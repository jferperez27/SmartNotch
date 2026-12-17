import SwiftUI

/// iMessage in the notch: recent conversations as rows (name, subject or group, last message,
/// unread count, time) and a composer under them that replies to the selected one.
struct MessagesTabView: View {
    @ObservedObject var messages: MessagesService
    var setComposing: (Bool) -> Void = { _ in }

    @State private var selectedID: String?
    @State private var draft = ""
    @State private var sentFlash = false
    @FocusState private var focused: Bool

    private var selected: ChatThread? {
        messages.threads.first { $0.id == selectedID } ?? messages.threads.first
    }

    var body: some View {
        switch messages.access {
        case .needsFullDiskAccess:
            PermissionCard(symbol: "lock.shield", title: "Messages needs Full Disk Access",
                           detail: "macOS keeps your conversations in a protected folder. SmartNotch only reads it, and picks it up as soon as access is on.",
                           button: "Open Privacy Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
        case .unknown where messages.threads.isEmpty:
            NotchPlaceholder(symbol: "message", title: "Loading conversations…")
        default:
            if messages.threads.isEmpty {
                NotchPlaceholder(symbol: "message", title: "No conversations yet")
            } else {
                content
            }
        }
    }

    private var content: some View {
        VStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(messages.threads.enumerated()), id: \.element.id) { i, thread in
                            if i > 0 { Rectangle().fill(.white.opacity(0.07)).frame(height: 1).padding(.leading, 56) }
                            ThreadRow(thread: thread, isSelected: thread.id == selected?.id,
                                      open: { messages.open(thread) })
                                .id(thread.id)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { messages.open(thread) }
                                .onTapGesture {
                                    withAnimation(.easeOut(duration: 0.15)) { selectedID = thread.id }
                                    focused = true
                                }
                        }
                    }
                }
                .onChange(of: messages.focusID) { _, id in
                    guard let id else { return }
                    selectedID = id
                    withAnimation { proxy.scrollTo(id, anchor: .top) }
                }
            }
            composer
        }
        .onAppear { if let f = messages.focusID { selectedID = f } }
        .onChange(of: focused) { _, on in setComposing(on) }
        .onDisappear { if focused { setComposing(false) } }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                TextField(placeholder, text: $draft)
                    .textFieldStyle(.plain)
                    .font(.notch(12.5, .medium))
                    .foregroundStyle(.white)
                    .focused($focused)
                    .onSubmit(send)
                    .onExitCommand { focused = false }
                if sentFlash {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(StatTone.good)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(.white.opacity(0.06)))
            .overlay(Capsule().strokeBorder(.white.opacity(focused ? 0.28 : 0.14), lineWidth: 1))

            Button(action: send) {
                ZStack {
                    Circle().fill(canSend ? MessageColors.iMessage : .white.opacity(0.12))
                    if messages.sending != nil {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Image(systemName: "paperplane.fill").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(canSend ? 1 : 0.4))
                            .offset(x: -1, y: 1)
                    }
                }
                .frame(width: 32, height: 32)
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!canSend)
            .help(selected.map { "Send to \($0.title)" } ?? "Send")

            Button {
                focused = true
                NSApp.orderFrontCharacterPalette(nil)
            } label: {
                Image(systemName: "face.smiling").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(.white.opacity(0.1)))
            }
            .buttonStyle(PressScaleStyle())
            .help("Emoji")
        }
        .overlay(alignment: .topLeading) {
            if let err = messages.lastError {
                Text(err).font(.notch(9.5, .medium)).foregroundStyle(StatTone.bad).lineLimit(1)
                    .offset(x: 14, y: -13)
            }
        }
    }

    private var placeholder: String {
        guard let s = selected else { return "Message" }
        return "\(s.service == .iMessage ? "iMessage" : "Text Message") to \(s.title)"
    }

    private var canSend: Bool {
        selected != nil && messages.sending == nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend, let thread = selected else { return }
        let text = draft
        Task {
            if await messages.send(text, to: thread) {
                draft = ""
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { sentFlash = true }
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                withAnimation { sentFlash = false }
            }
        }
    }
}

enum MessageColors {
    static let iMessage = Color(red: 0.16, green: 0.51, blue: 1.0)
    static let sms = Color(red: 0.20, green: 0.78, blue: 0.35)
    static let unread = Color(red: 0.95, green: 0.25, blue: 0.22)
}

private struct ThreadRow: View {
    let thread: ChatThread
    let isSelected: Bool
    var open: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ChatAvatar(thread: thread, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(thread.title).font(.notch(13, .bold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 4)
                    if thread.unread > 0 {
                        Text("\(thread.unread)").font(.notchDigits(10, .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17)
                            .background(Capsule().fill(MessageColors.unread))
                    }
                    if hovering {
                        Button(action: open) {
                            Image(systemName: "arrow.up.forward.app").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        .buttonStyle(PressScaleStyle())
                        .help("Open in Messages")
                    } else if let last = thread.last {
                        TimelineView(.periodic(from: .now, by: 30)) { ctx in
                            Text(MessageText.relative(last.date, now: ctx.date))
                                .font(.notchDigits(10, .medium)).foregroundStyle(.white.opacity(0.45))
                        }
                    }
                }
                if let sub = subtitle {
                    Text(sub).font(.notch(11, .medium)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                }
                Text(preview).font(.notch(11.5, thread.unread > 0 ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(thread.unread > 0 ? 0.92 : 0.7)).lineLimit(1)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(.white.opacity(isSelected ? 0.08 : hovering ? 0.04 : 0)))
        .onHover { hovering = $0 }
    }

    private var subtitle: String? {
        if let s = thread.last?.subject { return s }
        return thread.isGroup ? thread.groupName : nil
    }

    private var preview: String {
        guard let last = thread.last else { return "" }
        if last.isFromMe { return "You: \(last.preview)" }
        return last.preview
    }
}

/// Contact photo, or initials on the gray gradient Messages uses, with a service badge.
struct ChatAvatar: View {
    let thread: ChatThread
    var size: CGFloat = 40
    var badge = true

    var body: some View {
        ZStack {
            if let data = thread.avatar, let img = NSImage(data: data) {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Color(white: 0.62), Color(white: 0.44)], startPoint: .top, endPoint: .bottom)
                if thread.isGroup {
                    Image(systemName: "person.2.fill").font(.system(size: size * 0.36)).foregroundStyle(.white)
                } else {
                    Text(thread.initials).font(.system(size: size * 0.38, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            if badge {
                ZStack {
                    Circle().fill(thread.service == .iMessage ? MessageColors.iMessage : MessageColors.sms)
                    Image(systemName: "message.fill").font(.system(size: size * 0.2, weight: .bold)).foregroundStyle(.white)
                }
                .frame(width: size * 0.42, height: size * 0.42)
                .overlay(Circle().strokeBorder(.black, lineWidth: 2))
                .offset(x: 3, y: 3)
            }
        }
    }
}

/// Centered icon + line, for empty and loading states.
struct NotchPlaceholder: View {
    let symbol: String
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
            Text(title).font(.notch(12, .medium))
            if let detail { Text(detail).font(.notch(10)).foregroundStyle(.white.opacity(0.35)).multilineTextAlignment(.center) }
        }
        .foregroundStyle(.white.opacity(0.5))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A feature that needs something from the user first: what, why, and one button.
struct PermissionCard: View {
    let symbol: String
    let title: String
    let detail: String
    let button: String
    var action: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 28, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.notch(13, .bold)).foregroundStyle(.white)
                Text(detail).font(.notch(10.5)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                Button(action: action) {
                    Text(button).font(.notch(11, .bold)).foregroundStyle(.black)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(PressScaleStyle())
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
