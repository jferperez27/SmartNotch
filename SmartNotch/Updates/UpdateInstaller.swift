import Foundation
import Security

/// The file work of an update: fetch the zip, prove it's a sound copy of SmartNotch, swap it in.
enum UpdateInstaller {
    /// Refuses up front when the running copy can't be replaced where it is.
    static func checkLocation(_ app: URL) throws {
        // macOS runs a quarantined app from a hidden read-only copy until it's moved.
        if app.path.contains("/AppTranslocation/") { throw UpdateError.moveToApplications }
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: app.path),
              fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw UpdateError.notWritable }
    }

    @MainActor
    static func download(_ item: UpdateItem, progress: @MainActor (Double) -> Void) async throws -> Data {
        do {
            let request = URLRequest(url: item.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.unreachable }
            return try await collect(bytes, size: item.size, progress: progress)
        } catch let error as UpdateError {
            throw error
        } catch {
            throw UpdateError.unreachable
        }
    }

    /// Reads off the main thread, reporting each percent; gives up once there's more than was signed.
    private static func collect(_ bytes: URLSession.AsyncBytes, size: Int,
                                progress: @MainActor (Double) -> Void) async throws -> Data {
        var data = Data()
        data.reserveCapacity(min(max(size, 0), 200_000_000))
        let step = max(size / 100, 1)
        for try await byte in bytes {
            data.append(byte)
            guard data.count <= size else { throw UpdateError.badDownload }
            if data.count % step == 0 { await progress(Double(data.count) / Double(size)) }
        }
        return data
    }

    /// Unpacks `zip` next to `app`, checks it, and exchanges the two. Returns the folder that now
    /// holds the old version, to delete once it has quit. `app` is untouched if anything fails.
    static func replace(_ app: URL, with zip: Data, version: String, bundleID: String) throws -> URL {
        let fm = FileManager.default
        // Same volume as the app, so the exchange is a rename and not a copy.
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        do {
            let archive = work.appendingPathComponent("update.zip")
            let unpacked = work.appendingPathComponent("new", isDirectory: true)
            try zip.write(to: archive)
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-x", "-k", archive.path, unpacked.path]
            ditto.standardError = FileHandle.nullDevice
            try ditto.run()
            ditto.waitUntilExit()
            let fresh = unpacked.appendingPathComponent("SmartNotch.app", isDirectory: true)
            guard ditto.terminationStatus == 0 else { throw UpdateError.wrongApp }
            try verify(fresh, version: version, bundleID: bundleID)
            try exchange(fresh, app)
            return work
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    /// The right app, the promised version, and every file in it as it was signed.
    static func verify(_ app: URL, version: String, bundleID: String) throws {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleShortVersionString"] as? String == version,
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else { throw UpdateError.wrongApp }
    }

    /// Swaps two folders in one step, so there's never a moment without an app; on disks that
    /// can't, moves one out and the other in, and puts the old one back if that fails.
    private static func exchange(_ fresh: URL, _ app: URL) throws {
        if renamex_np(fresh.path, app.path, UInt32(RENAME_SWAP)) == 0 { return }
        guard errno == ENOTSUP || errno == EINVAL else { throw UpdateError.notWritable }
        let fm = FileManager.default
        let old = fresh.deletingLastPathComponent().appendingPathComponent("old.app")
        try fm.moveItem(at: app, to: old)
        do { try fm.moveItem(at: fresh, to: app) } catch {
            try? fm.moveItem(at: old, to: app)
            throw error
        }
    }

    /// Leaves a small helper behind that waits for this process to end, cleans up and opens the app.
    static func reopenAfterQuit(_ app: URL, removing leftovers: URL) throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; rm -rf "${2:?}"; exec /usr/bin/open "$3""#,
                            "sh", String(ProcessInfo.processInfo.processIdentifier), leftovers.path, app.path]
        try helper.run()
    }
}
