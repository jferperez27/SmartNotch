import CryptoKit
import XCTest
@testable import SmartNotch

final class AppVersionTests: XCTestCase {
    func testOrdering() {
        XCTAssertTrue(AppVersion("1.2.0") > AppVersion("1.1.9"))
        XCTAssertTrue(AppVersion("2.0.0") > AppVersion("1.9.9"))
        XCTAssertTrue(AppVersion("1.0.1") > AppVersion("1.0.0"))
        XCTAssertEqual(AppVersion("1.2"), AppVersion("1.2.0"))
        XCTAssertFalse(AppVersion("1.0.0") > AppVersion("1.0.0"))
    }

    func testToleratesPrereleaseAndJunk() {
        XCTAssertEqual(AppVersion("1.2.3-beta.1").description, "1.2.3")
        XCTAssertEqual(AppVersion("v0.1.0").parts, [0, 1, 0])
    }
}

final class UpdateLogicTests: XCTestCase {
    private let key = Curve25519.Signing.PrivateKey()

    func testOpensAFeedSignedWithTheKey() throws {
        let item = UpdateItem.sample()
        XCTAssertEqual(try UpdateLogic.open(signedFeed(item, key), key: key.publicKey), item)
    }

    func testRejectsForgedAndAlteredFeeds() throws {
        let item = UpdateItem.sample()
        let forged = try signedFeed(item, Curve25519.Signing.PrivateKey())
        XCTAssertThrowsError(try UpdateLogic.open(forged, key: key.publicKey), "someone else's key")

        // A real signature moved onto a different release.
        var feed = try XCTUnwrap(JSONSerialization.jsonObject(with: signedFeed(item, key)) as? [String: String])
        feed["payload"] = try JSONEncoder().encode(UpdateItem.sample(version: "9.9.9")).base64EncodedString()
        let altered = try JSONSerialization.data(withJSONObject: feed)
        XCTAssertThrowsError(try UpdateLogic.open(altered, key: key.publicKey))

        XCTAssertThrowsError(try UpdateLogic.open(JSONEncoder().encode(item), key: key.publicKey), "unsigned")
        XCTAssertThrowsError(try UpdateLogic.open(Data("not json".utf8), key: key.publicKey))
    }

    func testOnlySecureAddresses() throws {
        for url in ["http://example.com/a.zip", "ftp://x/y", "file:///tmp/a.zip", "http://127.0.0.1.example.com/a"] {
            XCTAssertThrowsError(try UpdateLogic.open(signedFeed(.sample(url: url), key), key: key.publicKey), url)
        }
    }

    func testIsUpdateOnlyWhenNewerAndSupported() {
        let item = UpdateItem.sample(version: "1.2.0")
        XCTAssertTrue(UpdateLogic.isUpdate(item, current: "1.1.0", system: "14.0.0"))
        XCTAssertFalse(UpdateLogic.isUpdate(item, current: "1.2.0", system: "14.0.0"))
        XCTAssertFalse(UpdateLogic.isUpdate(item, current: "1.3.0", system: "14.0.0"), "never downgrades")
        XCTAssertFalse(UpdateLogic.isUpdate(item, current: "1.1.0", system: "13.6.1"), "needs a newer macOS")
    }

    func testDownloadMustMatchSizeAndChecksum() {
        let zip = Data("the real app".utf8)
        let item = UpdateItem.sample(download: zip)
        XCTAssertTrue(UpdateLogic.matches(item, download: zip))
        XCTAssertFalse(UpdateLogic.matches(item, download: Data("the evil app".utf8)), "same size, other bytes")
        XCTAssertFalse(UpdateLogic.matches(item, download: Data(zip.dropLast())))
    }

    func testSourceNeedsFeedAndKey() {
        let good = ["SNUpdateFeed": "https://example.com/update.json",
                    "SNUpdateKey": key.publicKey.rawRepresentation.base64EncodedString()]
        XCTAssertNotNil(UpdateSource(info: good))
        XCTAssertNil(UpdateSource(info: [:]), "built from source")
        XCTAssertNil(UpdateSource(info: good.merging(["SNUpdateKey": "nope"]) { $1 }))
        XCTAssertNil(UpdateSource(info: good.merging(["SNUpdateFeed": "http://example.com"]) { $1 }))
        XCTAssertNil(UpdateSource(info: Bundle.main.infoDictionary), "this build must not replace itself")
    }
}

final class UpdateInstallerTests: XCTestCase {
    private var folder: URL!
    private var app: URL { folder.appendingPathComponent("Installed/SmartNotch.app") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("update-\(UUID().uuidString)")
        try makeApp(at: app, version: "1.0.0")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testReplacesTheApp() throws {
        let old = try UpdateInstaller.replace(app, with: zip(version: "1.1.0"), version: "1.1.0", bundleID: "test.app")
        XCTAssertEqual(try version(of: app), "1.1.0")
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "the old copy stays until the app quits")
        try FileManager.default.removeItem(at: old)
    }

    func testLeavesTheAppAloneWhenTheDownloadIsWrong() throws {
        let cases: [(String, Data)] = [
            ("not a zip", Data("junk".utf8)),
            ("another version", try zip(version: "1.0.5")),
            ("another app", try zip(version: "1.1.0", id: "other.app")),
            ("changed after signing", try zip(version: "1.1.0", tamper: true)),
        ]
        for (name, data) in cases {
            XCTAssertThrowsError(try UpdateInstaller.replace(app, with: data, version: "1.1.0", bundleID: "test.app"), name)
            XCTAssertEqual(try version(of: app), "1.0.0", name)
        }
    }

    func testRefusesPlacesItCantReplace() {
        let hidden = URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/SmartNotch.app")
        XCTAssertThrowsError(try UpdateInstaller.checkLocation(hidden)) { XCTAssertEqual($0 as? UpdateError, .moveToApplications) }
        XCTAssertThrowsError(try UpdateInstaller.checkLocation(URL(fileURLWithPath: "/System/Applications/Chess.app"))) {
            XCTAssertEqual($0 as? UpdateError, .notWritable)
        }
        XCTAssertNoThrow(try UpdateInstaller.checkLocation(app))
    }

    // MARK: Tiny signed apps

    private func makeApp(at url: URL, version: String, id: String = "test.app", tamper: Bool = false) throws {
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: contents.appendingPathComponent("MacOS/SmartNotch").path)
        let resource = contents.appendingPathComponent("Resources/a.txt")
        try Data("original".utf8).write(to: resource)
        let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version,
                    "CFBundleExecutable": "SmartNotch", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        try run("/usr/bin/codesign", "--force", "-s", "-", url.path)
        if tamper { try Data("altered!".utf8).write(to: resource) }
    }

    private func zip(version: String, id: String = "test.app", tamper: Bool = false) throws -> Data {
        let place = folder.appendingPathComponent(UUID().uuidString)
        let source = place.appendingPathComponent("SmartNotch.app"), out = place.appendingPathComponent("a.zip")
        try makeApp(at: source, version: version, id: id, tamper: tamper)
        try run("/usr/bin/ditto", "-c", "-k", "--keepParent", source.path, out.path)
        return try Data(contentsOf: out)
    }

    private func version(of app: URL) throws -> String? {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        return (try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?["CFBundleShortVersionString"] as? String
    }

    private func run(_ tool: String, _ args: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, tool)
    }
}

@MainActor
final class UpdateCheckerTests: XCTestCase {
    private let key = Curve25519.Signing.PrivateKey()
    private let defaults = UserDefaults(suiteName: "UpdateCheckerTests")!

    override func setUp() { defaults.removePersistentDomain(forName: "UpdateCheckerTests") }

    private func checker(current: String, feed: Data?) -> UpdateChecker {
        UpdateChecker(currentVersion: current,
                      source: UpdateSource(feed: URL(string: "https://example.com/update.json")!, key: key.publicKey),
                      defaults: defaults, fetch: { _ in feed })
    }

    func testFindsNewerRelease() async throws {
        let c = checker(current: "0.1.0", feed: try signedFeed(.sample(version: "0.2.0"), key))
        await c.check()
        XCTAssertEqual(c.available?.version, "0.2.0")
        XCTAssertEqual(c.phase, .available)
    }

    func testIgnoresSameOrOlder() async throws {
        let c = checker(current: "1.0.0", feed: try signedFeed(.sample(version: "1.0.0"), key))
        await c.check()
        XCTAssertNil(c.available)
        XCTAssertEqual(c.phase, .upToDate)
    }

    func testReportsProblems() async throws {
        let offline = checker(current: "1.0.0", feed: nil)
        await offline.check()
        XCTAssertEqual(offline.phase, .failed(.unreachable))
        let forged = checker(current: "1.0.0", feed: try signedFeed(.sample(version: "2.0.0"), Curve25519.Signing.PrivateKey()))
        await forged.check()
        XCTAssertEqual(forged.phase, .failed(.badFeed))
        XCTAssertNil(forged.available)
    }

    func testBackgroundChecksAnnounceEachVersionOnceAndHideFailures() async throws {
        let feed = try signedFeed(.sample(version: "2.0.0"), key)
        var announced = 0
        for _ in 0..<2 {
            let c = checker(current: "1.0.0", feed: feed)
            c.onNewVersion = { announced += 1 }
            await c.checkQuietly()
            XCTAssertEqual(c.phase, .available, "still offered in the menu")
        }
        XCTAssertEqual(announced, 1)
        let offline = checker(current: "1.0.0", feed: nil)
        await offline.checkQuietly()
        XCTAssertEqual(offline.phase, .idle)
    }

    func testCopiesBuiltFromSourceNeverCheck() async {
        let c = UpdateChecker(currentVersion: "1.0.0", source: nil, defaults: defaults,
                              fetch: { _ in XCTFail("must not go online"); return nil })
        await c.check()
        XCTAssertFalse(c.isSupported)
        XCTAssertEqual(c.phase, .idle)
    }

    func testConfigRoundTrip() throws {
        var cfg = DisplayConfig()
        XCTAssertTrue(cfg.behavior.autoCheckUpdates)
        cfg.behavior.autoCheckUpdates = false
        let back = try ConfigMigrator.decode(try ConfigMigrator.encode(cfg))
        XCTAssertFalse(back.behavior.autoCheckUpdates)
    }
}

private extension UpdateItem {
    static func sample(version: String = "1.3.0", url: String = "https://example.com/a.zip", download: Data = Data()) -> UpdateItem {
        UpdateItem(version: version, url: URL(string: url)!, size: download.count,
                   sha256: SHA256.hash(data: download).map { String(format: "%02x", $0) }.joined(),
                   minimumSystem: "14.0", notes: "Fixes")
    }
}

private func signedFeed(_ item: UpdateItem, _ key: Curve25519.Signing.PrivateKey) throws -> Data {
    let payload = try JSONEncoder().encode(item)
    return try JSONSerialization.data(withJSONObject: ["payload": payload.base64EncodedString(),
                                                       "signature": key.signature(for: payload).base64EncodedString()])
}

@MainActor
final class BrightnessActivityTests: XCTestCase {
    func testKindDurationAndAlwaysAllowed() {
        XCTAssertEqual(TransientActivity.brightness(percent: 50).kind, .brightness)
        XCTAssertEqual(TransientActivity.brightness(percent: 50).duration, 1.4, accuracy: 0.01)
        let center = ActivityCenter()
        center.present(.brightness(percent: 30))
        XCTAssertEqual(center.current, .brightness(percent: 30), "brightness shows without being enabled, like volume")
    }

    func testOptInDefaults() {
        let e = DisplayConfig().extras
        XCTAssertTrue(e.brightnessActivity)
        XCTAssertTrue(e.volumeActivity)
    }
}
