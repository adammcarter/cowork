import Darwin
import Foundation

/// Where a dispatch's capture is in its one life.
///
/// Round 5's finding 6 cut the earlier sum type down to what a volatile model
/// can actually establish. During execution cowork keeps no durable bytes and
/// no durable counters, so owner loss destroys the ring, the count and the
/// position together — and a recovered state carrying an exact pre-seal byte
/// coordinate would be reporting a number nobody took.
///
/// So there are four cases and none of them carries a live coordinate.
public enum CaptureState: Equatable, Sendable {
    /// Armed. Nothing is public: no reads, no cursors, no generation.
    case active
    /// Never armed, and why. `resource_limit` is the one reason today.
    case disabled(reason: String)
    /// One generation, sealed, immutable, named.
    case sealed(generation: String)
    /// There is no readable generation, and this is why — `seal_failed`,
    /// `owner_lost_before_seal`, `not_sealed`.
    case unavailable(reason: String)

    /// The two strings a record stores. Two rather than one encoded word, so a
    /// person reading `record.json` sees which case it is and why without
    /// having to parse anything.
    var stored: (state: String, detail: String?) {
        switch self {
        case .active: ("active", nil)
        case let .disabled(reason): ("disabled", reason)
        case let .sealed(generation): ("sealed", generation)
        case let .unavailable(reason): ("unavailable", reason)
        }
    }

    /// What was written, put back. `nil` for a spelling this build has never
    /// heard of: a capture state cowork cannot rebuild faithfully is one it
    /// must not rebuild at all, and reading an unknown word as `active` would
    /// claim a running capture for a dispatch that ended years ago.
    static func restored(state: String?, detail: String?) -> CaptureState? {
        switch state {
        case "active": .active
        case "disabled": .disabled(reason: detail ?? "unstated")
        case "sealed": detail.map { .sealed(generation: $0) }
        case "unavailable": .unavailable(reason: detail ?? "unstated")
        default: nil
        }
    }
}

/// One immutable sealed generation: the manifest that describes it and the raw
/// per-source extents it carries.
///
/// **One self-describing file, and that is the whole of the crash protocol.**
/// Round 5's finding 5 asked for exactly this rather than a directory of
/// segments: the generation and the dispatch record are two durable objects, a
/// rename can atomically publish one filesystem object and cannot atomically
/// update the record that names it, so the fewer objects there are the fewer
/// crash points there are to recover from.
///
/// ```
///   temp (same directory, exclusive)
///     → write → fsync → rename → fsync(parent) → COMMIT the record
///                                                 ▲
///                              the sole reader-visible publication point
/// ```
///
/// A crash anywhere before the record commit leaves an unreferenced file and a
/// record that still says `active`, which the owner-loss reconciler settles as
/// **output unavailable from the source start** — never empty, and never
/// complete. That is the price of not spilling periodically, and it was
/// accepted with its eyes open.
public enum OutputGeneration {
    /// The directory a dispatch's bytes live in, under the records root, beside
    /// the record and never inside a caller-supplied workspace.
    ///
    /// The trust argument is the design's: `workspace: null` is first class and
    /// has no project to live in; the workspace is caller-supplied and the
    /// previous slice found a hijack through one; a `.cowork/` inside a repo
    /// gets committed; and one records root is one trust domain, ownership- and
    /// symlink-checked before a single tool is served.
    public static func directory(of id: DispatchID, under root: URL) -> URL {
        root.appendingPathComponent(id.value).appendingPathComponent("output")
    }

    /// The first line of every generation. A file that does not start with it
    /// is not one of these, whatever its name says.
    private static let magic = "cowork-output-1\n"

    /// What one source occupies in a generation, and what it cost.
    public struct SourceExtent: Equatable, Sendable, Codable {
        public let offset: Int
        public let length: Int
        /// `eof`, `read_fault`, `forced_cutoff` or `owner_lost`.
        public let end: String
        /// The `errno` a read fault carried, and nothing on any other ending.
        public let errno: Int32?
        public let bytesRead: UInt64
        public let bytesEvicted: UInt64
        /// FNV-1a over this source's extent alone, so a page can verify the
        /// bytes it is about to return rather than the whole file it came from.
        public let checksum: String

        public var ending: CaptureEnding {
            CaptureEnding.named(end, errno: errno) ?? .forcedCutoff
        }
    }

    /// Everything the file says about itself.
    public struct Manifest: Equatable, Sendable, Codable {
        public let version: Int
        public let dispatch: String
        public let generation: String
        public let stdout: SourceExtent
        public let stderr: SourceExtent

        public func extent(of source: OutputSource) -> SourceExtent {
            source == .standardOutput ? stdout : stderr
        }
    }

    // MARK: Sealing

    /// Seal both channels into one generation, or say why there is none.
    ///
    /// Answers a `CaptureState` rather than throwing, because every failure
    /// here is a fact about the CAPTURE and never about the ending: a seal that
    /// could not be written may change only the capture state, and it must
    /// never delay, erase or rewrite a verdict that has already committed
    /// (finding 8).
    public static func seal(_ captured: CapturedOutput, of id: DispatchID,
                            under root: URL) -> CaptureState {
        let home = directory(of: id, under: root)
        do {
            // A plain file occupying this path is the ordinary way this fails,
            // and it fails HERE — before anything is written and before
            // anything is claimed.
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            return .unavailable(reason: "seal_failed")
        }

        let generation = "g_" + UUID().uuidString
        let payload = captured.standardOutput.bytes + captured.standardError.bytes
        let manifest = Manifest(
            version: 1, dispatch: id.value, generation: generation,
            stdout: extent(of: captured.standardOutput, at: 0),
            stderr: extent(of: captured.standardError, at: captured.standardOutput.bytes.count))
        guard let header = try? JSONEncoder().encode(manifest) else {
            return .unavailable(reason: "seal_failed")
        }

        var file = Data(magic.utf8)
        file.append(Data("\(header.count)\n".utf8))
        file.append(header)
        file.append(payload)

        return write(file, named: generation, into: home)
            ? .sealed(generation: generation)
            : .unavailable(reason: "seal_failed")
    }

    private static func extent(of source: CapturedSource, at offset: Int) -> SourceExtent {
        var errno: Int32?
        if case let .readFault(number) = source.ending { errno = number }
        return SourceExtent(offset: offset, length: source.bytes.count,
                            end: source.ending.name, errno: errno,
                            bytesRead: source.bytesRead, bytesEvicted: source.bytesEvicted,
                            checksum: String(checksum(source.bytes)))
    }

    /// temp → write → fsync → rename → fsync(parent).
    ///
    /// Every step in that order and none of them skipped. A rename publishes
    /// the file atomically; without the first `fsync` the rename can be durable
    /// while the CONTENTS are not, and without the second the rename itself can
    /// be lost — leaving a name that points at nothing after a power failure.
    private static func write(_ bytes: Data, named generation: String, into home: URL) -> Bool {
        // The temp lives in the SAME directory, because `rename(2)` is atomic
        // only within one filesystem and a temporary directory elsewhere is not
        // guaranteed to be on this one.
        let temporary = home.appendingPathComponent(".\(generation).partial")
        let opened = temporary.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        }
        guard opened >= 0 else { return false }

        var wrote = true
        var written = 0
        bytes.withUnsafeBytes { source in
            while written < bytes.count {
                // Short writes and `EINTR` are ordinary on a large payload, and
                // a loop that treated either as an error would refuse a seal
                // that was working.
                let taken = Darwin.write(opened, source.baseAddress!.advanced(by: written),
                                         bytes.count - written)
                if taken < 0 {
                    if Darwin.errno == EINTR { continue }
                    wrote = false
                    return
                }
                if taken == 0 { wrote = false; return }
                written += taken
            }
        }
        if wrote { wrote = fsync(opened) == 0 }
        Darwin.close(opened)

        guard wrote else {
            _ = temporary.withUnsafeFileSystemRepresentation { $0.map { Darwin.unlink($0) } }
            return false
        }

        let published = home.appendingPathComponent(generation)
        let renamed = temporary.withUnsafeFileSystemRepresentation { from -> Bool in
            published.withUnsafeFileSystemRepresentation { to -> Bool in
                guard let from, let to else { return false }
                return Darwin.rename(from, to) == 0
            }
        }
        guard renamed else {
            _ = temporary.withUnsafeFileSystemRepresentation { $0.map { Darwin.unlink($0) } }
            return false
        }

        // The parent directory, so the NAME survives too. A file synced into a
        // directory entry nobody synced is a generation the record points at
        // and the filesystem has forgotten.
        let parent = home.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        }
        if parent >= 0 {
            _ = fsync(parent)
            Darwin.close(parent)
        }
        return true
    }

    // MARK: Reading

    /// The manifest of one named generation, or `nil` when there is no longer a
    /// generation by that name to read.
    ///
    /// An immutable generation is not an IMMORTAL one: a purge, a quota or a
    /// person with a shell can take it away between two pages, and the answer
    /// then is that the bytes were there and are not — never silence and never
    /// the end of a traversal.
    public static func manifest(_ generation: String, of id: DispatchID,
                                under root: URL) -> Manifest? {
        let file = directory(of: id, under: root).appendingPathComponent(generation)
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        // The header is bounded by construction — two short lines and a JSON
        // object describing two extents — so this reads a fixed prefix rather
        // than the payload it describes.
        guard let prefix = try? handle.read(upToCount: 65536),
              let (header, _) = split(prefix) else { return nil }
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: header),
              manifest.generation == generation, manifest.dispatch == id.value else { return nil }
        return manifest
    }

    /// One source's whole extent, verified against the checksum sealed with it.
    ///
    /// Verified rather than trusted: the extent is bounded by the retention
    /// budget, so checking it costs a read of something already known to be
    /// small, and returning bytes a checksum disagrees with would be handing
    /// back corruption as an answer.
    public static func bytes(of source: OutputSource, in manifest: Manifest,
                             of id: DispatchID, under root: URL) -> Data? {
        let extent = manifest.extent(of: source)
        guard extent.length > 0 else { return Data() }
        let file = directory(of: id, under: root).appendingPathComponent(manifest.generation)
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: 65536),
              let (_, payloadStart) = split(prefix) else { return nil }
        try? handle.seek(toOffset: UInt64(payloadStart + extent.offset))
        guard let bytes = try? handle.read(upToCount: extent.length),
              bytes.count == extent.length,
              String(checksum(bytes)) == extent.checksum else { return nil }
        return bytes
    }

    /// The header bytes and where the payload begins, or `nil` for a file that
    /// is not one of these.
    private static func split(_ prefix: Data) -> (header: Data, payloadStart: Int)? {
        let magic = Data(Self.magic.utf8)
        guard prefix.count > magic.count, prefix.prefix(magic.count) == magic else { return nil }
        let rest = prefix.dropFirst(magic.count)
        guard let newline = rest.firstIndex(of: UInt8(ascii: "\n")),
              let length = Int(String(decoding: rest[rest.startIndex..<newline], as: UTF8.self)),
              length > 0 else { return nil }
        let headerStart = newline + 1
        guard prefix.count >= headerStart + length else { return nil }
        return (Data(prefix[headerStart..<(headerStart + length)]), headerStart + length)
    }

    /// FNV-1a, 64 bits.
    ///
    /// An integrity check and not a signature, and the difference is stated
    /// rather than implied: this catches a truncated write, a torn rename and a
    /// disk that returned the wrong block. It is not a defence against somebody
    /// who can write into the records root — such an attacker already owns the
    /// store outright, which is the same reasoning the turn journal's seal
    /// records about itself.
    static func checksum(_ bytes: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash &*= 0x1000_0000_01b3
        }
        return hash
    }
}

/// Which of a worker's two channels a question is about.
///
/// Closed, and required at every surface that takes one. Cowork observed no
/// chronology ACROSS the two descriptors, so there is no merged stream to
/// offer and a default channel would be cowork choosing which half of an
/// answer the caller meant.
public enum OutputSource: String, Equatable, Sendable {
    case standardOutput = "stdout"
    case standardError = "stderr"
}
