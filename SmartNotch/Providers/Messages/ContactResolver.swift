import Foundation
import Contacts

/// Turns phone numbers and emails into contact names and photos. Contacts is asked for only
/// when Messages is switched on; without access, conversations simply show the number.
final class ContactResolver: @unchecked Sendable {
    struct Match: Equatable { var name: String; var image: Data? }

    private let lock = NSLock()
    private var table: [String: Match] = [:]
    private var loaded = false

    /// Lookup key for a handle: lowercased email, or the last 10 digits of a phone number
    /// (so "+1 (555) 010-0000" and "5550100000" agree).
    static func key(for handle: String) -> String {
        if handle.contains("@") { return handle.lowercased().trimmingCharacters(in: .whitespaces) }
        let digits = handle.filter(\.isNumber)
        return String(digits.suffix(10))
    }

    private var isLoaded: Bool { lock.withLock { loaded } }
    private func save(_ built: [String: Match]) { lock.withLock { table = built; loaded = true } }

    func lookup(_ handle: String) -> Match? {
        lock.lock(); defer { lock.unlock() }
        let k = Self.key(for: handle)
        return k.isEmpty ? nil : table[k]
    }

    /// Asks for Contacts access once, then indexes every contact's numbers and emails. Off the main thread.
    func load(force: Bool = false) async {
        guard !isLoaded || force else { return }
        let store = CNContactStore()
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .notDetermined:
            guard (try? await store.requestAccess(for: .contacts)) == true else { return }
        case .authorized:
            break
        default:
            return
        }
        let built = await Task.detached(priority: .utility) { Self.index(store) }.value
        save(built)
    }

    private static func index(_ store: CNContactStore) -> [String: Match] {
        let keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                                       CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor,
                                       CNContactThumbnailImageDataKey as CNKeyDescriptor, CNContactOrganizationNameKey as CNKeyDescriptor]
        var out: [String: Match] = [:]
        let request = CNContactFetchRequest(keysToFetch: keys)
        try? store.enumerateContacts(with: request) { c, _ in
            var name = CNContactFormatter.string(from: c, style: .fullName) ?? ""
            if name.isEmpty { name = c.organizationName }
            guard !name.isEmpty else { return }
            let m = Match(name: name, image: c.thumbnailImageData)
            for p in c.phoneNumbers { let k = key(for: p.value.stringValue); if !k.isEmpty { out[k] = m } }
            for e in c.emailAddresses { out[key(for: e.value as String)] = m }
        }
        return out
    }
}
