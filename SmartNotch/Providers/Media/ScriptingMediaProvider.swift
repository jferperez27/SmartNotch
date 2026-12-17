import AppKit
import Combine

/// Fallback for Spotify and Apple Music. Fully event-driven: both apps post a distributed
/// notification on every play/pause/track change, and only then do we run one `osascript`
/// query for the details. No timers; extrapolation handles the playhead.
@MainActor
final class ScriptingMediaProvider: MediaProvider {
    enum App: String, CaseIterable {
        case spotify = "com.spotify.client"
        case music = "com.apple.Music"

        var appName: String { self == .spotify ? "Spotify" : "Music" }
        var notification: Notification.Name {
            Notification.Name(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
        }
    }

    private let subject = CurrentValueSubject<NowPlaying?, Never>(nil)
    private var observers: [NSObjectProtocol] = []
    private var activeApp: App?
    private var queryTask: Task<Void, Never>?

    var nowPlaying: NowPlaying? { subject.value }
    var nowPlayingPublisher: AnyPublisher<NowPlaying?, Never> { subject.eraseToAnyPublisher() }

    func start() {
        guard observers.isEmpty else { return }
        for app in App.allCases {
            let o = DistributedNotificationCenter.default().addObserver(forName: app.notification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh(app) }
            }
            observers.append(o)
        }
        for app in App.allCases where Self.isRunning(app) { refresh(app) }
    }

    func stop() {
        observers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        observers.removeAll()
        queryTask?.cancel()
    }

    static func isRunning(_ app: App) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: app.rawValue).isEmpty
    }

    private func refresh(_ app: App) {
        // Never `tell` an app that isn't running: that would launch it.
        guard Self.isRunning(app) else {
            if activeApp == app { activeApp = nil; subject.send(nil) }
            return
        }
        queryTask?.cancel()
        queryTask = Task { [weak self] in
            let result = await Shell.run("/usr/bin/osascript", ["-e", ScriptingParser.script(for: app)])
            guard !Task.isCancelled, let self else { return }
            guard var np = ScriptingParser.parse(output: result.stdout, app: app) else {
                if activeApp == app { activeApp = nil; subject.send(nil) }
                return
            }
            // Don't let a paused app clobber one that is actively playing.
            if let other = subject.value, other.isPlaying, activeApp != app, !np.isPlaying { return }
            if np.artworkData == nil, let url = ScriptingParser.artworkURL(from: result.stdout) {
                np.artworkData = try? await URLSession.shared.data(from: url).0
            } else if np.artworkData == nil, app == .music {
                np.artworkData = try? Data(contentsOf: ScriptingParser.musicArtworkFile)
            }
            activeApp = app
            subject.send(np)
        }
    }

    func send(_ command: MediaCommand) {
        guard let app = activeApp ?? App.allCases.first(where: Self.isRunning) else { return }
        let verb: String
        switch command {
        case .play: verb = "play"
        case .pause: verb = "pause"
        case .togglePlayPause: verb = "playpause"
        case .next: verb = "next track"
        case .previous: verb = "previous track"
        case .seek(let t): verb = "set player position to \(t)"
        }
        Task { _ = await Shell.run("/usr/bin/osascript", ["-e", "tell application id \"\(app.rawValue)\" to \(verb)"]) }
    }
}

enum ScriptingParser {
    static let musicArtworkFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("smartnotch-art.dat")

    static func script(for app: ScriptingMediaProvider.App) -> String {
        switch app {
        case .spotify:
            return """
            tell application "Spotify"
              try
                set pState to player state as string
                set trk to current track
                return pState & "\\n" & (name of trk) & "\\n" & (artist of trk) & "\\n" & (album of trk) & "\\n" & (duration of trk) & "\\n" & (player position) & "\\n" & (artwork url of trk)
              on error
                return "stopped"
              end try
            end tell
            """
        case .music:
            return """
            tell application "Music"
              try
                set pState to player state as string
                set trk to current track
                try
                  set artData to data of artwork 1 of trk
                  set fh to open for access POSIX file "\(musicArtworkFile.path)" with write permission
                  set eof fh to 0
                  write artData to fh
                  close access fh
                end try
                return pState & "\\n" & (name of trk) & "\\n" & (artist of trk) & "\\n" & (album of trk) & "\\n" & (duration of trk) & "\\n" & (player position) & "\\n"
              on error
                return "stopped"
              end try
            end tell
            """
        }
    }

    /// Output: state, title, artist, album, duration, position, artworkURL (one per line).
    /// Spotify reports duration in milliseconds, Music in seconds.
    static func parse(output: String, app: ScriptingMediaProvider.App, now: Date = Date()) -> NowPlaying? {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 6, lines[0] != "stopped" else { return nil }
        let state: PlaybackState = lines[0] == "playing" ? .playing : .paused
        // Locale-safe decimal parse (AppleScript may print "12,5").
        func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let rawDuration = num(lines[4])
        let duration = app == .spotify ? rawDuration / 1000 : rawDuration
        return NowPlaying(title: lines[1], artist: lines[2], album: lines[3], artworkData: nil,
                          duration: duration, elapsedAtReference: num(lines[5]), referenceDate: now,
                          rate: state == .playing ? 1 : 0, state: state, sourceBundleID: app.rawValue)
    }

    static func artworkURL(from output: String) -> URL? {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count >= 7 else { return nil }
        let s = lines[6].trimmingCharacters(in: .whitespaces)
        return s.hasPrefix("http") ? URL(string: s) : nil
    }
}

enum Shell {
    struct Result { var status: Int32; var stdout: String }

    static func run(_ path: String, _ args: [String]) async -> Result {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            let box = DataBox()
            out.fileHandleForReading.readabilityHandler = { h in box.append(h.availableData) }
            p.terminationHandler = { proc in
                out.fileHandleForReading.readabilityHandler = nil
                let rest = out.fileHandleForReading.readDataToEndOfFile()
                let all = box.appending(rest)
                cont.resume(returning: Result(status: proc.terminationStatus,
                                              stdout: String(decoding: all, as: UTF8.self).trimmingCharacters(in: .newlines)))
            }
            do { try p.run() } catch { cont.resume(returning: Result(status: -1, stdout: "")) }
        }
    }
}

final class DataBox: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    func appending(_ d: Data) -> Data { lock.lock(); defer { lock.unlock() }; data.append(d); return data }
}
