import Darwin
import Foundation

/// The per-dispatch, append-only view of a running capture. Its queue is
/// deliberately outside the guardian: descriptor delivery must only append to
/// the ring, never wait for disk.
final class LiveMirror: @unchecked Sendable {
    private final class Channel: @unchecked Sendable {
        let name: String
        let ring: CaptureRing
        var cursor: UInt64 = 0
        var gap: UInt64 = 0
        var generation = 0
        var bytes = 0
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
            guard read.cursor != channel.cursor || read.gap > 0 else { continue }
            channel.cursor = read.cursor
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
        let text = ["bytes-read: \(channel.cursor)", "mirror-bytes: \(channel.bytes)",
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
        guard arguments.count == 6, arguments[0] == "monitor", arguments[2] == "--records",
              arguments[4] == "--for" else { return 64 }
        let index = URL(fileURLWithPath: arguments[3]).appendingPathComponent(".monitors")
            .appendingPathComponent(arguments[1])
        guard let id = try? String(contentsOf: index, encoding: .utf8), !id.isEmpty else { return 66 }
        FileHandle.standardOutput.write(Data("monitoring: \(id.trimmingCharacters(in: .whitespacesAndNewlines))\n".utf8))
        return 0
    }
}
