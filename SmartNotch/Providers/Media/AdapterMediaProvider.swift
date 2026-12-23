import AppKit
import Combine

/// Pure parser for the adapter's line-delimited JSON, kept separate so it can be fixture-tested.
enum AdapterEvent: Equatable {
    /// `artworkSame`: the artwork is the one sent last time (omitted to save re-encoding it).
    case nowPlaying(NowPlaying, pid: Int32?, artworkSame: Bool)
    case empty
    case error(String)
}

enum AdapterParser {
    static func parse(line: Data, now: Date = Date()) -> AdapterEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        if let err = obj["error"] as? String { return .error(err) }
        if obj["empty"] != nil { return .empty }
        guard let title = obj["title"] as? String, !title.isEmpty else { return .empty }

        let playing = (obj["playing"] as? NSNumber)?.boolValue ?? false
        let rate = (obj["rate"] as? NSNumber)?.doubleValue ?? (playing ? 1 : 0)
        let ts = (obj["timestamp"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? now
        var art: Data?
        if let b64 = obj["artwork"] as? String { art = Data(base64Encoded: b64) }
        let np = NowPlaying(title: title,
                            artist: obj["artist"] as? String ?? "",
                            album: obj["album"] as? String ?? "",
                            artworkData: art,
                            duration: (obj["duration"] as? NSNumber)?.doubleValue ?? 0,
                            elapsedAtReference: (obj["elapsed"] as? NSNumber)?.doubleValue ?? 0,
                            referenceDate: ts, rate: rate,
                            state: playing ? .playing : .paused,
                            sourceBundleID: nil)
        return .nowPlaying(np, pid: (obj["pid"] as? NSNumber)?.int32Value,
                           artworkSame: (obj["artworkSame"] as? NSNumber)?.boolValue ?? false)
    }
}

/// Talks to MediaRemote through the `libsnadapter.dylib` shim loaded into Apple's
/// `/usr/bin/perl` (macOS 15.4+ blocks MediaRemote for other processes). Event-driven:
/// the child only writes when something changes, and it is killed on `stop()`.
@MainActor
final class AdapterMediaProvider: MediaProvider {
    private let subject = CurrentValueSubject<NowPlaying?, Never>(nil)
    private var process: Process?
    /// The running helper's stdin: playback commands go here instead of starting a process each.
    private var commands: FileHandle?
    /// Artwork from the last message that carried it (later ones may say it's unchanged).
    private var lastArtwork: Data?
    private var isStopping = false
    /// Called if the adapter can't run, so a fallback can take over.
    var onFailure: (() -> Void)?
    /// Called the first time a run delivers any event (used to recover from the fallback).
    var onFirstEvent: (() -> Void)?
    /// Whether the current run has delivered any event.
    private(set) var hasReceivedData = false
    private var policy = AdapterRestartPolicy()
    private var startedAt = Date()
    private var restartTask: Task<Void, Never>?

    var isRunning: Bool { process != nil }

    var nowPlaying: NowPlaying? { subject.value }
    var nowPlayingPublisher: AnyPublisher<NowPlaying?, Never> { subject.eraseToAnyPublisher() }

    static let perlLoader = """
    use strict; use DynaLoader;
    my ($lib, $fn) = @ARGV;
    my $h = DynaLoader::dl_load_file($lib, 0) or die "load failed";
    my $s = DynaLoader::dl_find_symbol($h, $fn) or die "symbol missing";
    my $x = DynaLoader::dl_install_xsub("main::f", $s);
    &$x();
    """

    static var libraryPath: String? {
        Bundle.main.resourceURL?.appendingPathComponent("libsnadapter.dylib").path
    }

    func start() {
        restartTask?.cancel(); restartTask = nil
        guard process == nil else { return }
        guard let lib = Self.libraryPath, FileManager.default.fileExists(atPath: lib) else {
            onFailure?(); return
        }
        isStopping = false
        hasReceivedData = false
        startedAt = Date()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", Self.perlLoader, lib, "adapter_stream"]
        let out = Pipe(), input = Pipe()
        p.standardOutput = out
        p.standardInput = input   // also how the helper knows we're gone: EOF ends it
        p.standardError = FileHandle.nullDevice
        lastArtwork = nil

        let buffer = LineBuffer()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            for line in buffer.append(data) {
                guard let event = AdapterParser.parse(line: line) else { continue }
                Task { @MainActor in self?.handle(event) }
            }
        }
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.processExited() }
        }
        do {
            try p.run()
            process = p
            commands = input.fileHandleForWriting
        } catch {
            onFailure?()
        }
    }

    /// Start again with a clean failure count (after wake, or when probing from the fallback).
    func restartFresh() {
        policy.reset()
        start()
    }

    func stop() {
        isStopping = true
        restartTask?.cancel(); restartTask = nil
        process?.standardOutput.flatMap { ($0 as? Pipe)?.fileHandleForReading.readabilityHandler = nil }
        try? commands?.close()
        commands = nil
        process?.terminate()
        process = nil
    }

    private func processExited() {
        guard !isStopping else { return }
        process = nil
        try? commands?.close()
        commands = nil
        switch policy.processExited(ranFor: Date().timeIntervalSince(startedAt), receivedData: hasReceivedData) {
        case .restart(let delay):
            // Keep showing the last track through a brief restart instead of flashing "nothing playing".
            restartTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
                guard !Task.isCancelled, let self, !self.isStopping else { return }
                self.start()
            }
        case .giveUp:
            subject.send(nil)
            onFailure?()
        }
    }

    private func handle(_ event: AdapterEvent) {
        switch event {
        case .error:
            stop(); onFailure?()
        case .empty:
            markData()
            subject.send(nil)
        case .nowPlaying(var np, let pid, let artworkSame):
            markData()
            if artworkSame { np.artworkData = lastArtwork } else { lastArtwork = np.artworkData }
            if let pid { np.sourceBundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier }
            subject.send(np)
        }
    }

    private func markData() {
        let first = !hasReceivedData
        hasReceivedData = true
        if first { onFirstEvent?() }
    }

    func send(_ command: MediaCommand) {
        if let commands, process != nil {
            let line: String
            switch command {
            case .play: line = "c 0"
            case .pause: line = "c 1"
            case .togglePlayPause: line = "c 2"
            case .next: line = "c 4"
            case .previous: line = "c 5"
            case .seek(let t): line = "s \(t)"
            }
            // SIGPIPE is ignored app-wide, so a helper that just died makes this throw, not crash.
            if (try? commands.write(contentsOf: Data((line + "\n").utf8))) != nil { return }
        }
        guard let lib = Self.libraryPath else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", Self.perlLoader, lib, "adapter_send"]
        var env = ProcessInfo.processInfo.environment
        switch command {
        case .play: env["SN_CMD"] = "0"
        case .pause: env["SN_CMD"] = "1"
        case .togglePlayPause: env["SN_CMD"] = "2"
        case .next: env["SN_CMD"] = "4"
        case .previous: env["SN_CMD"] = "5"
        case .seek(let t): env["SN_POS"] = String(t)
        }
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}

/// Splits a byte stream into complete lines. Thread-safe: it is fed from a pipe's background queue.
final class LineBuffer: @unchecked Sendable {
    private var pending = Data()
    private let lock = NSLock()

    func append(_ data: Data) -> [Data] {
        lock.lock(); defer { lock.unlock() }
        pending.append(data)
        var lines: [Data] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            lines.append(pending.subdata(in: pending.startIndex..<nl))
            pending.removeSubrange(pending.startIndex...nl)
        }
        return lines
    }
}
