import Darwin
import Foundation

/// The per-dispatch, append-only view of a running capture. Its queue is
/// deliberately outside the guardian: descriptor delivery must only append to
/// the ring, never wait for disk.
final class LiveMirror: @unchecked Sendable {
    private final class Channel: @unchecked Sendable {
        let name: String
        let ring: CaptureRing
        /// How far this mirror has published, in the bytes the ring PRODUCES.
        var cursor: UInt64 = 0
        var gap: UInt64 = 0
        var generation = 0
        var bytes = 0
        /// What the worker WROTE, raw, as the ring counted it off the
        /// descriptor. Its own number rather than the cursor, because redaction
        /// separates the two: the cursor is a position in what may be published
        /// yet, and publishing it under this name would report a hold-back as
        /// bytes that never arrived.
        var bytesRead: UInt64 = 0
        init(_ name: String, _ ring: CaptureRing) { self.name = name; self.ring = ring }
    }

    private let directory: URL
    private let bound: Int
    private let queue = DispatchQueue(label: "cowork.live-mirror", qos: .utility)
    private let channels: [Channel]
    private var timer: DispatchSourceTimer?
    private var sequence: UInt64 = 0

    init?(directory: URL, bound: Int, output: CaptureRing, errors: CaptureRing) {
        guard bound > 0 else { return nil }
        self.directory = directory
        self.bound = bound
        channels = [Channel("stdout", output), Channel("stderr", errors)]
    }

    func start() {
        queue.async {
            guard (try? FileManager.default.createDirectory(at: self.directory,
                                                            withIntermediateDirectories: true)) != nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(5))
            timer.setEventHandler { self.flush() }
            self.timer = timer
            timer.resume()
        }
    }

    func stop() {
        queue.sync { timer?.cancel(); timer = nil; flush() }
    }

    private func flush() {
        for channel in channels {
            let read = channel.ring.read(since: channel.cursor)
            // Bytes that ARRIVED are news even when none of them may be
            // published yet: a delivery held back in full so that a pattern
            // spanning it can still be matched must still move the account, or
            // the mirror would report the worker as having gone quiet.
            guard read.cursor != channel.cursor || read.gap > 0
                    || read.bytesRead != channel.bytesRead else { continue }
            channel.cursor = read.cursor
            channel.bytesRead = read.bytesRead
            channel.gap += read.gap
            if !read.bytes.isEmpty { append(read.bytes, to: channel) }
            sequence &+= 1
            publish(channel)
        }
    }

    private func append(_ data: Data, to channel: Channel) {
        let file = directory.appendingPathComponent(channel.name)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        channel.bytes += data.count
        if channel.generation == 0, channel.bytes >= bound / 2 {
            let old = directory.appendingPathComponent("\(channel.name).0")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.copyItem(at: file, to: old)
            channel.generation += 1
        }
    }

    private func publish(_ channel: Channel) {
        let text = ["bytes-read: \(channel.bytesRead)", "mirror-bytes: \(channel.bytes)",
                    "mirror-gap-bytes: \(channel.gap)", "mirror-generation: \(channel.generation)",
                    "flush-sequence: \(sequence)", "last-arrival-flush: \(sequence)",
                    "stream: live", ""].joined(separator: "\n")
        let account = directory.appendingPathComponent("\(channel.name).account")
        let temporary = directory.appendingPathComponent(".\(channel.name).account.\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: temporary.path, contents: Data(text.utf8)) else { return }
        _ = temporary.path.withCString { source in account.path.withCString { destination in rename(source, destination) } }
    }
}

public enum MonitorDirective {
    public static func token(for id: DispatchID) -> String {
        let encoded = id.value.unicodeScalars.map { String($0.value, radix: 36) }.joined()
        return String((encoded + String(repeating: "M", count: 24)).prefix(24))
    }

    public static func rendered(for id: DispatchID) -> String {
        let executable = ProcessInfo.processInfo.arguments.first ?? "cowork"
        let root = ProcessInfo.processInfo.environment["COWORK_RECORDS"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cowork/dispatches").path
        return "monitor: '\(executable)' monitor \(token(for: id)) --records '\(root)' --for 60s"
    }

    public static func run(arguments: [String]) -> Int32 {
        guard arguments.count == 4 || arguments.count == 6,
              arguments[0] == "monitor", arguments[2] == "--records",
              arguments.count == 4 || arguments[4] == "--for" else { return 64 }

        let root = URL(fileURLWithPath: arguments[3])
        let index = root.appendingPathComponent(".monitors").appendingPathComponent(arguments[1])
        guard let named = try? String(contentsOf: index, encoding: .utf8) else { return 66 }
        let identifier = named.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty else { return 66 }

        let bound = arguments.count == 6 ? duration(arguments[5]) : nil
        guard arguments.count == 4 || bound != nil else { return 64 }
        return Monitor(root: root, id: DispatchID(value: identifier), bound: bound).observe()
    }

    /// The command deliberately has one narrow duration spelling: it is a
    /// bound supplied by cowork, never a human-facing duration parser.
    private static func duration(_ text: String) -> TimeInterval? {
        guard text.last == "s", let seconds = Double(text.dropLast()), seconds >= 0 else { return nil }
        return seconds
    }
}

/// An argv monitor only reads already-durable facts. In particular it never
/// renders a record: records contain task, standing prose and declared reasons,
/// each of which is worker or caller text rather than cowork's own voice.
private struct Monitor {
    private struct Account: Equatable {
        let bytesRead: UInt64
        let sequence: UInt64
    }

    let root: URL
    let id: DispatchID
    let bound: TimeInterval?

    func observe() -> Int32 {
        let store: FileSystemDispatchRecords
        do {
            store = try FileSystemDispatchRecords(openingExistingRoot: root)
        } catch {
            line("monitor: records root unavailable: \(root.path)")
            return 66
        }

        let stream = root.appendingPathComponent(id.value).appendingPathComponent("live/stdout")
        line("monitor: transitions include every terminal state; progress is at most once a minute; do not filter this stream or an ending can be lost; stream: \(stream.path)")

        let deadline = bound.map { Date().addingTimeInterval($0) }
        var observedState: DispatchState?
        var account: Account?
        var nextProgress = Date()

        while true {
            guard let record = try? store.record(id) else {
                line("monitor: record unavailable: \(id.value)")
                return 66
            }

            if record.state != observedState, record.state != .queued, record.state != .launching {
                line("state: \(record.state.rawValue)")
                observedState = record.state
            }
            if record.state.isTerminal {
                if let verdict = record.verdict {
                    line("verdict: \(verdict.state.rawValue) (\(verdict.strength.rawValue))")
                }
                return 0
            }

            let now = Date()
            let currentAccount = readAccount(at: stream.deletingLastPathComponent()
                .appendingPathComponent("stdout.account"))
            if now >= nextProgress {
                if let currentAccount, currentAccount.bytesRead != account?.bytesRead {
                    line("progress: bytes-read: \(currentAccount.bytesRead)")
                } else if currentAccount == account {
                    // A mirror account is the only evidence this monitor has
                    // about mirror freshness. It says nothing about whether the
                    // worker is quiet, so that word is intentionally absent.
                    line("mirror-stale: stdout mirror account did not advance")
                }
                account = currentAccount
                nextProgress = now.addingTimeInterval(60)
            } else if let currentAccount {
                account = currentAccount
            }

            if let deadline, now >= deadline { return 0 }
            if ownerIsGone(for: record) {
                line("unreconciled: the dispatch owner is gone; no worker outcome is established")
                return 70
            }
            usleep(100_000)
        }
    }

    private func readAccount(at file: URL) -> Account? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        var bytesRead: UInt64?
        var sequence: UInt64?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("bytes-read:") {
                bytesRead = UInt64(line.dropFirst("bytes-read:".count).trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("flush-sequence:") {
                sequence = UInt64(line.dropFirst("flush-sequence:".count).trimmingCharacters(in: .whitespaces))
            }
        }
        guard let bytesRead, let sequence else { return nil }
        return Account(bytesRead: bytesRead, sequence: sequence)
    }

    private func ownerIsGone(for record: DispatchRecord) -> Bool {
        guard let owner = record.owner else { return false }
        let lease = EpochLease.file(root: root, epoch: owner)
        return (try? RecordLock(leasing: lease).withExclusionIfFree { true }) ?? false
    }

    private func line(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }
}
