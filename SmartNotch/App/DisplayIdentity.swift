import AppKit

enum DisplayIdentity {
    /// Stable across reconnects, unlike `CGDirectDisplayID`.
    static func uuid(for id: CGDirectDisplayID) -> String {
        guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
              let s = CFUUIDCreateString(nil, u) as String? else { return "display-\(id)" }
        return s
    }

    struct Info: Identifiable, Equatable {
        var id: String          // uuid
        var name: String
        var hasNotch: Bool
        var isBuiltIn: Bool
    }

    static func connected() -> [Info] {
        NSScreen.screens.map { s in
            let info = ScreenInfo(s)
            return Info(id: uuid(for: info.displayID), name: s.localizedName,
                        hasNotch: NotchGeometry.hardwareNotch(for: info) != nil, isBuiltIn: info.isBuiltIn)
        }
    }
}
