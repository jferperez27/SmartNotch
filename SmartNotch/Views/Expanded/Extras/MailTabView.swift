import SwiftUI

/// Gmail as triage rather than chat: a compact unread list on the left and the selected message
/// as a card on the right, with one-click Archive / Mark read / Star / Reply. Acting on a message
/// moves straight on to the next, so clearing the inbox is a run of single clicks.
struct MailTabView: View {
    @ObservedObject var mail: MailService
    var setComposing: (Bool) -> Void = { _ in }
    var openSettings: () -> Void = {}

    @State private var selectedID: String?

    private var selected: MailItem? { mail.items.first { $0.id == selectedID } ?? mail.items.first }

    var body: some View {
        switch mail.account {
        case .needsSetup:
            PermissionCard(symbol: "envelope.badge.shield.half.filled", title: "Connect Gmail",
                           detail: "Add your Google OAuth client in Settings once, then sign in. Mail is read straight from Google; nothing passes through anyone else.",
                           button: "Open Gmail Settings", action: openSettings)
        case .signedOut:
            PermissionCard(symbol: "envelope", title: "Sign in to Gmail",
                           detail: "See unread mail in the notch and archive, star or reply without opening a browser.",
                           button: "Sign in with Google") { mail.signIn() }
        case .signingIn:
            NotchPlaceholder(symbol: "safari", title: "Finish signing in in your browser…")
        case .failed(let message):
            PermissionCard(symbol: "exclamationmark.triangle", title: "Gmail couldn't connect", detail: message,
                           button: "Try Again") { mail.signIn() }
        case .signedIn(let email):
            if mail.items.isEmpty {
                InboxZero(email: email)
            } else {
                HStack(spacing: 12) {
                    list(email: email).frame(width: 196)
                    if let item = selected {
                        MailCard(item: item, mail: mail, setComposing: setComposing, next: { advance(from: item) })
                            .id(item.id)
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                    removal: .opacity))
                    }
                }
                .onChange(of: mail.focusID) { _, id in if let id { selectedID = id } }
                .onAppear { if let f = mail.focusID { selectedID = f } }
            }
        }
    }

    private func list(email: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Inbox").font(.notch(12, .bold)).foregroundStyle(.white)
                Text("\(mail.items.count)").font(.notchDigits(9.5, .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).frame(minHeight: 15)
                    .background(Capsule().fill(MailColors.gmail))
                Spacer()
                Button { mail.refresh() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.45))
                }
                .buttonStyle(PressScaleStyle())
                .help("Check now (\(email))")
            }
            .padding(.horizontal, 6)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 2) {
                    ForEach(mail.items) { item in
                        MailRow(item: item, isSelected: item.id == selected?.id)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { selectedID = item.id } }
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }
            }
        }
    }

    /// After a message leaves the list, select the one that took its place.
    private func advance(from item: MailItem) {
        guard let i = mail.items.firstIndex(where: { $0.id == item.id }) else { return }
        let rest = mail.items.filter { $0.id != item.id }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            selectedID = rest.isEmpty ? nil : rest[min(i, rest.count - 1)].id
        }
    }
}

enum MailColors {
    static let gmail = Color(red: 0.92, green: 0.26, blue: 0.21)
    static let star = Color(red: 1.0, green: 0.78, blue: 0.2)
    private static let palette: [Color] = [
        Color(red: 0.26, green: 0.52, blue: 0.96), Color(red: 0.20, green: 0.66, blue: 0.33), Color(red: 0.98, green: 0.74, blue: 0.02),
        Color(red: 0.92, green: 0.26, blue: 0.21), Color(red: 0.61, green: 0.35, blue: 0.85), Color(red: 0.0, green: 0.64, blue: 0.68),
        Color(red: 0.95, green: 0.47, blue: 0.13),
    ]
    /// Stable color per sender, like Gmail's letter avatars.
    static func avatar(for email: String) -> Color {
        let h = email.lowercased().unicodeScalars.reduce(UInt32(5381)) { ($0 << 5) &+ $0 &+ $1.value }
        return palette[Int(h % UInt32(palette.count))]
    }
}

private struct MailRow: View {
    let item: MailItem
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Circle().fill(item.isImportant ? MailColors.star : MailColors.gmail).frame(width: 6, height: 6).padding(.top, 5)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(item.sender).font(.notch(11.5, .bold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 2)
                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                        Text(MessageText.relative(item.date, now: ctx.date)).font(.notchDigits(9.5, .medium))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }
                Text(item.subject).font(.notch(10.5, .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(isSelected ? 0.1 : 0)))
    }
}

/// The selected message: who, what, the opening lines, and what to do with it.
private struct MailCard: View {
    let item: MailItem
    @ObservedObject var mail: MailService
    var setComposing: (Bool) -> Void
    var next: () -> Void

    @State private var replying = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(MailColors.avatar(for: item.fromEmail))
                    Text(item.initials.prefix(1)).font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white)
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.sender).font(.notch(12, .bold)).foregroundStyle(.white).lineLimit(1)
                    Text(item.fromEmail).font(.notch(9.5, .medium)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { act(item.isStarred ? .unstar : .star) } label: {
                    Image(systemName: item.isStarred ? "star.fill" : "star").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(item.isStarred ? MailColors.star : .white.opacity(0.45))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(PressScaleStyle())
                .help(item.isStarred ? "Unstar" : "Star")
            }
            Text(item.subject).font(.notch(13, .semibold)).foregroundStyle(.white).lineLimit(1)

            if replying {
                replyBox
            } else {
                Text(item.snippet).font(.notch(11, .regular)).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                actions
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .overlay {
            if mail.busy.contains(item.id) { ProgressView().controlSize(.small).tint(.white) }
        }
        .onChange(of: focused) { _, on in setComposing(on) }
        .onDisappear { if focused { setComposing(false) } }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            MailActionButton(title: "Archive", symbol: "archivebox.fill", primary: true) { act(.archive) }
            MailActionButton(title: "Read", symbol: "envelope.open") { act(.markRead) }
            MailActionButton(title: "Reply", symbol: "arrowshape.turn.up.left.fill") {
                withAnimation(.easeOut(duration: 0.18)) { replying = true }
                focused = true
            }
            Spacer(minLength: 0)
            Button { mail.open(item) } label: {
                Image(systemName: "arrow.up.forward.square").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .buttonStyle(PressScaleStyle())
            .help("Open in Gmail")
        }
    }

    private var replyBox: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextField("Reply to \(item.sender)…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.notch(11.5, .medium))
                .foregroundStyle(.white)
                .lineLimit(2...3)
                .focused($focused)
                .onExitCommand(perform: cancelReply)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.35)))
            HStack(spacing: 6) {
                if let e = mail.lastError { Text(e).font(.notch(9.5)).foregroundStyle(StatTone.bad).lineLimit(1) }
                Spacer(minLength: 0)
                MailActionButton(title: "Cancel", symbol: "xmark", action: cancelReply)
                MailActionButton(title: "Send", symbol: "paperplane.fill", primary: true) {
                    let text = draft
                    Task {
                        if await mail.reply(text, to: item) {
                            focused = false
                            next()
                        }
                    }
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func cancelReply() {
        focused = false
        withAnimation(.easeOut(duration: 0.18)) { replying = false }
    }

    private func act(_ action: MailAction) {
        if action != .star && action != .unstar { next() }
        Task { await mail.perform(action, on: item) }
    }
}

private struct MailActionButton: View {
    let title: String
    let symbol: String
    var primary = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.notch(10.5, .bold))
                .labelStyle(.titleAndIcon)
                .foregroundStyle(primary ? .black : .white.opacity(0.85))
                .padding(.horizontal, 10).frame(height: 24)
                .background(Capsule().fill(primary ? Color.white : .white.opacity(0.12)))
        }
        .buttonStyle(PressScaleStyle())
    }
}

private struct InboxZero: View {
    let email: String
    @State private var appeared = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 30, weight: .semibold))
                .foregroundStyle(StatTone.good)
                .scaleEffect(appeared ? 1 : 0.6).opacity(appeared ? 1 : 0)
            VStack(alignment: .leading, spacing: 2) {
                Text("You're all caught up").font(.notch(14, .bold)).foregroundStyle(.white)
                Text("Nothing unread · \(email)").font(.notch(10.5)).foregroundStyle(.white.opacity(0.45))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { appeared = true } }
    }
}
