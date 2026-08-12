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
        /// How many occurrences of a credential cowork itself resolved were
        /// replaced in this source before these bytes were sealed (ADR 006
        /// clause 7, which asks for the fact as well as the replacement).
        ///
        /// ABSENT means a generation sealed by a build that replaced nothing,
        /// and it is read as zero because that is what such a build did.
        ///
        /// **Optional rather than a version bump, and the difference is what
        /// the version MEANS here.** The version is the scope of the shape a
        /// reader must understand to judge a generation at all — the sweep
        /// refuses to act on any other — and a reader that has never heard of
        /// this field still knows the extent, the ending and the loss exactly.
        /// Bumping would have made every generation already on disk
        /// unjudgeable, to record a count nobody had taken for them anyway.
        public let redactions: Int?

        public var ending: CaptureEnding {
            CaptureEnding.named(end, errno: errno) ?? .forcedCutoff
        }
    }

    /// Everything the file says about itself.
    public struct Manifest: Equatable, Sendable, Codable {
        public let version: Int
        public let dispatch: String
        public let generation: String
        /// Where this generation falls in the order cowork sealed them.
        ///
        /// **A counter cowork owns, and not a time.** Nothing in CoworkKit
        /// persists a clock and a `DispatchID` is a random v4 UUID, so the
        /// quota's "choose the oldest" had no input at all — and the only
        /// number within reach, the filesystem's, is one `touch` away from
        /// making a generation immortal or the first victim. Recording the
        /// order at seal dissolves that hazard rather than answering it: there
        /// is no stamp to distrust, no skew to reason about, and a restored
        /// backup carries its own ordering with it.
        ///
        /// ABSENT means a generation sealed before this counter existed. It is
        /// read as older than everything carrying a number, because that is
        /// what it is; it is not read as zero, which would be cowork inventing
        /// a position in an order it never recorded.
        public let sequence: Int?
        /// The second, on the sealing machine's own clock, that this generation
        /// was sealed at.
        ///
        /// **A time and not an order, because they answer different questions.**
        /// `sequence` says which of two generations cowork sealed first, which
        /// is all the quota ever needed; it cannot say how long ago either of
        /// them happened, and "older than ninety days" has nothing to ask it.
        /// So the age rule gets a clock of its own, and it is the machine's:
        /// best effort, and a badly wrong clock is a hazard cowork cannot
        /// detect. The alternative was no age rule at all.
        ///
        /// ABSENT means a generation sealed before this field existed —
        /// version 2 or older. It is read as unjudgeable rather than as the
        /// epoch, which would make every one of them instantly expired.
        public let sealedAtUnixSeconds: Int?
        public let stdout: SourceExtent
        public let stderr: SourceExtent

        /// `sealed_at_unix_seconds` on the disk, spelled exactly that way.
        ///
        /// The rest of this record encodes camelCase, so the seal time needs
        /// saying out loud: a durable file format's field name is contract, and
        /// the encoder's default is not a decision anybody made. A build that
        /// recorded the time under a different name would round-trip through
        /// its own decoder perfectly and every other reader of the file would
        /// find nothing there.
        enum CodingKeys: String, CodingKey {
            case version, dispatch, generation, sequence, stdout, stderr
            case sealedAtUnixSeconds = "sealed_at_unix_seconds"
        }

        public func extent(of source: OutputSource) -> SourceExtent {
            source == .standardOutput ? stdout : stderr
        }
    }

    /// What this build writes, and the bump IS the shape's scope: version 1 is
    /// the manifest before a generation recorded where it fell in the seal
    /// order, and version 2 is the one before it recorded when the seal
    /// happened. A reader holding either knows the absence is a fact about the
    /// build that wrote it rather than damage.
    ///
    /// The age sweep judges THIS version and no other: below it there is no
    /// time to read, and above it the field may be spelled the same and mean
    /// something else.
    static let currentVersion = 3

    // MARK: Sealing

    /// Seal both channels into one generation, or say why there is none — and
    /// leave the root's sealed generations inside `ceiling` either way.
    ///
    /// Answers a `CaptureState` rather than throwing, because every failure
    /// here is a fact about the CAPTURE and never about the ending: a seal that
    /// could not be written may change only the capture state, and it must
    /// never delay, erase or rewrite a verdict that has already committed
    /// (finding 8).
    ///
    /// **One claim over the whole root, held across all of it.** The ceiling is
    /// about a disk that every dispatch and every cowork process over this root
    /// shares, so measuring, minting the seal order, publishing and reclaiming
    /// have to be one indivisible step — see `SealedOutputQuota.claimed(root:)`
    /// for what two stations do to a ceiling without it. A claim that could not
    /// be taken fails the seal rather than proceeding without it.
    ///
    /// Both rules are enforced whatever became of this seal. A generation that
    /// could not be written changes nothing about what the generations already
    /// on the disk are occupying, or about how long they have been there.
    ///
    /// **Age first, then the ceiling.** The order is decided rather than
    /// incidental: with the age rule second, the quota would choose its victim
    /// from a root the age rule had not finished with, and two transcripts
    /// would go where one was needed. Running it first means nothing is deleted
    /// twice and the quota only ever considers what age left behind.
    ///
    /// `age` is `retention.ttl_seconds`. It defaults to the standing ninety
    /// days for the reason the ceiling defaults to the standing budget — absent
    /// is a machine that made no choice, never one that chose no limit.
    public static func seal(_ captured: CapturedOutput, of id: DispatchID,
                            under root: URL, ceiling: Int,
                            age: Int = RetentionBudget.default.ttlSeconds) -> CaptureState {
        SealedOutputQuota.claimed(root: root) {
            let sealed = published(captured, of: id, under: root)
            SealedTranscriptAge.expire(under: root, olderThan: age)
            SealedOutputQuota.reclaim(under: root, ceiling: ceiling)
            return sealed
        } ?? .unavailable(reason: "seal_failed")
    }

    /// The generation itself: one self-describing file, published by rename.
    ///
    /// Split out from `seal` so the claim's span reads as the one thing it is.
    /// Only ever called with the root claimed — the seal order it mints is a
    /// maximum read off the disk, and two sealers reading one maximum would
    /// mint one number twice.
    private static func published(_ captured: CapturedOutput, of id: DispatchID,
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
            version: currentVersion, dispatch: id.value, generation: generation,
            sequence: SealedOutputQuota.nextSealOrder(under: root),
            // Taken here rather than passed in, because this IS the moment the
            // generation is sealed at. A time handed down from the caller would
            // be the moment the worker ended, which is not the same thing and
            // is not what the field says.
            sealedAtUnixSeconds: Int(Date().timeIntervalSince1970),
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
                            checksum: String(checksum(source.bytes)),
                            redactions: source.redactions)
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
        guard let read = header(from: handle),
              read.manifest.generation == generation,
              read.manifest.dispatch == id.value else { return nil }
        return read.manifest
    }

    /// What one generation says about itself, or `nil` for a file that says
    /// nothing readable — one this build cannot decode, or one that is not a
    /// generation at all.
    ///
    /// Named by PATH rather than by dispatch and generation, because the sweep
    /// walks the root and holds the file it found rather than an identifier to
    /// look one up by. It reads the header and stops: the sweep asks this of
    /// every generation under the root each time it runs, and a generation is
    /// bounded by the retention budget rather than by anything small.
    ///
    /// ONE read for both rules. The quota wants the seal order and the age rule
    /// wants the seal time, and they are two fields of one bounded header — a
    /// reader each would be two walks of the root per sweep for nothing.
    static func manifest(at file: URL) -> Manifest? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return header(from: handle)?.manifest
    }

    /// The manifest at the front of an open generation, and where its payload
    /// begins.
    ///
    /// A small bound first and the large one only if the header did not fit in
    /// it. The header is two short lines and a JSON object describing two
    /// extents, so the small read is the one always taken — and the difference
    /// is worth the second branch, because reading 64 KiB of a generation's
    /// PAYLOAD to find the number in front of it is a cost the quota pays once
    /// per generation per seal.
    private static func header(from handle: FileHandle)
        -> (manifest: Manifest, payloadStart: Int)? {
        for bound in [4096, 65536] {
            try? handle.seek(toOffset: 0)
            guard let prefix = try? handle.read(upToCount: bound) else { return nil }
            if let (header, start) = split(prefix),
               let manifest = try? JSONDecoder().decode(Manifest.self, from: header) {
                return (manifest, start)
            }
            // The whole file was shorter than the bound, so there is nothing
            // further along for a wider read to find.
            if prefix.count < bound { return nil }
        }
        return nil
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
        guard let read = header(from: handle) else { return nil }
        try? handle.seek(toOffset: UInt64(read.payloadStart + extent.offset))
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
