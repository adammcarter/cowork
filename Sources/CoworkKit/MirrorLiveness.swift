import Foundation

/// What ONE read of a dispatch's live mirror establishes — and, much more
/// importantly, what it does not.
///
/// **There is no arrival clock here, and its absence is the design.** "When did
/// the worker last write" is not derivable from anything on disk, and three
/// separate mechanisms were measured separating an arrival from an append:
///
///  1. **Credential hold-back.** `CaptureRing.append` → `CredentialRedactor.consume`
///     holds back `credentialLength − 1` bytes. Measured: a worker wrote 9 bytes
///     and `live/stdout` **did not exist** 11.95s later, while the account read
///     `bytes-read: 9` and `mirror-bytes: 0`. Bounded in SIZE; unbounded in
///     TIME, because it lasts as long as the worker stays quiet.
///  2. **Teardown.** `live/<channel>` reliably disappears before
///     `live/<channel>.account`, so the data file's absence dates nothing.
///  3. **A wedged mirror.** Measured under SIGSTOP, `live/stdout`'s age ran
///     2.99s → 11.02s while nothing whatever was knowable — indistinguishable
///     from a quiet worker.
///
/// And the detector that would have caught the first does not work:
/// `bytes-read` minus `mirror-bytes` was −63 in one run and +117 in another,
/// because redaction arithmetic moves it both ways. It differs permanently for
/// every credentialed dispatch, so refusing on a difference is a permanent
/// refusal rather than a detector.
///
/// What survives is worth having. `now − mtime(<channel>.account)` is the age of
/// a file COWORK ITSELF writes, so it is a genuine ONE-SHOT test of cowork's own
/// flusher — the fact `Monitor` needs two `mirror-heartbeat` samples to
/// establish. Measured under SIGSTOP it tracked the wedge exactly (0.01s → 1.04s
/// → 3.03s → 8.05s, then 0.55s after SIGCONT) and never exceeded ~1.03s while
/// healthy.
public struct MirrorLiveness: Equatable, Sendable {
    /// What the mirror ACCOUNTED for on each channel. Never a file size and
    /// never file existence: `live/<channel>` does not exist until the first
    /// append, and a held-back credential can keep it from existing for as long
    /// as the worker stays quiet.
    public let stdoutBytesRead: UInt64
    public let stderrBytesRead: UInt64
    /// `now − mtime(<channel>.account)`, clamped at zero, and the MIN over the
    /// two accounts.
    ///
    /// The MINIMUM, because `publish()` writes both accounts inside one beat, so
    /// the fresher of the two IS the most recent beat either channel witnessed —
    /// the same fact `Monitor` reads by taking `.max()` over the heartbeat
    /// counters (`LiveMirror.swift:268`); a later counter and a smaller age are
    /// two spellings of one statement. The maximum would call a healthy mirror
    /// stale on the strength of whichever channel happened to be written
    /// microseconds later, and a dispatch whose stderr never moves would go
    /// stale within five seconds of starting while its stdout beat every second.
    ///
    /// CLAMPED, and the clamp is not defensive tidiness. `rename()` carries the
    /// temp file's mtime — measured, a 2.0s-old temp renamed produced a
    /// destination mtime 2.004s in the past — and the same mechanism runs the
    /// other way when a clock steps backwards or a records root sits on a
    /// network filesystem. A reader acts on what it is told, and `quiet −3s` is
    /// worse than silence.
    public let publishedAgo: TimeInterval

    public init(stdoutBytesRead: UInt64, stderrBytesRead: UInt64,
                publishedAgo: TimeInterval) {
        self.stdoutBytesRead = stdoutBytesRead
        self.stderrBytesRead = stderrBytesRead
        self.publishedAgo = publishedAgo
    }

    /// Whether the mirror accounted for anything at all, on either channel.
    /// Both together, because "the worker has said nothing" is a claim about a
    /// dispatch and not about a descriptor — diagnostics, progress bars and
    /// provider chatter all land on stderr.
    public var isSilent: Bool { stdoutBytesRead == 0 && stderrBytesRead == 0 }

    /// Whether cowork's own flusher has stopped publishing.
    public var isStale: Bool { publishedAgo >= Self.stallAfter }

    /// How long a beat may stand still before the flusher is named stalled.
    ///
    /// THE ONE STATEMENT OF THE RULE, and `Monitor` (`LiveMirror.swift`) now
    /// reads it here. It briefly held a private copy of the same number — a
    /// duplication taken deliberately, and declared temporary in both files,
    /// because this value could not be reached from a `private static` on a
    /// private type until both surfaces had landed. Both have. A status and a
    /// monitor answer "has the flusher stopped?" from the same number, which is
    /// what stops two readers of one dispatch disagreeing about it.
    ///
    /// The beat is one second. Measured, a healthy mirror never exceeded 1.03s
    /// of account age, so five is comfortably past any scheduling jitter, never
    /// false-alarms, and stays far inside the minute between progress lines.
    public static let stallAfter: TimeInterval = 5
}

/// Whatever can look at a dispatch's live mirror — or, honestly, cannot.
///
/// A protocol rather than a concrete type because `Status` holds
/// `DispatchRecords`, which has no root: `rootDirectory` exists only on
/// `FileSystemDispatchRecords`. A reader is therefore something a caller
/// supplies or does not, and `nil` means no block at all rather than a block of
/// zeroes. That is the same treatment `owner: Epoch?` already gets on the same
/// initialiser, and for the same reason — a reader with no way to look must say
/// nothing rather than report `no output yet` about a worker nobody looked for.
public protocol LiveMirrorReader: Sendable {
    /// What one read establishes, or `nil` when there was nothing to read.
    ///
    /// `nil` and a zeroed reading are different answers and a caller acts
    /// differently on them, so a mirror that is absent, unreadable or has
    /// published no account yet is never flattened into "the worker said
    /// nothing".
    func liveness(of id: DispatchID) -> MirrorLiveness?
}

/// The reader over a real records root.
///
/// It `stat`s TWO FIXED PATHS and never lists `live/`. Measured in a real one,
/// the directory carries Foundation's own write-then-rename debris
/// (`stdout.sb-eb45c177-WbqpsT`), `LiveMirror`'s `.{channel}.account.<UUID>`
/// temps, and `<channel>.0` rotation copies (`LiveMirror.swift:115-118`) — so a
/// reader that enumerated to find its channels would find files that are not
/// channels, and what a caller is told about a worker would depend on debris.
public struct FileSystemLiveMirrorReader: LiveMirrorReader {
    private let root: URL

    /// Built from the STORE rather than from a path, so the root a reader looks
    /// under is the root the records are in by construction and cannot be a
    /// second copy of the same string that drifted.
    public init(records: FileSystemDispatchRecords) {
        root = records.rootDirectory
    }

    public func liveness(of id: DispatchID) -> MirrorLiveness? {
        let live = root.appendingPathComponent(id.value).appendingPathComponent("live")
        let stdout = account(at: live.appendingPathComponent("stdout.account"))
        let stderr = account(at: live.appendingPathComponent("stderr.account"))
        // The FRESHER of whichever accounts are there. Nothing readable at all
        // is nothing to say, not a reading of zero.
        guard let freshest = [stdout?.publishedAgo, stderr?.publishedAgo]
            .compactMap({ $0 }).min() else { return nil }
        return MirrorLiveness(stdoutBytesRead: stdout?.bytesRead ?? 0,
                              stderrBytesRead: stderr?.bytesRead ?? 0,
                              publishedAgo: freshest)
    }

    /// One channel's account, as the two facts this surface may state.
    private struct Account {
        let bytesRead: UInt64
        let publishedAgo: TimeInterval
    }

    /// The same fields `Monitor.account(at:)` reads, parsed the same way.
    ///
    /// A second parser rather than a shared one, and stated rather than hidden:
    /// `Monitor` is a private type inside `LiveMirror.swift` and its reader is
    /// private to it. What is shared is the FORMAT `LiveMirror.publish` writes
    /// (`LiveMirror.swift:123-134`), and both readers take the same two keys off
    /// it by prefix, so a field added there is ignored by both.
    private func account(at file: URL) -> Account? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        var bytesRead: UInt64?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false)
        where line.hasPrefix("bytes-read:") {
            bytesRead = UInt64(line.dropFirst("bytes-read:".count)
                .trimmingCharacters(in: .whitespaces))
        }
        // `bytes-read` and NEVER whether `live/<channel>` exists. An account
        // without the field is an account this build cannot read, which is
        // nothing to say rather than zero bytes.
        guard let bytesRead else { return nil }
        guard let written = (try? FileManager.default
            .attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else {
            // The bytes are readable and the clock is not. An age nobody
            // established must not be invented, and the age is what makes the
            // byte counts safe to read — without it a wedged mirror's stale
            // counts would be reported as a live worker's.
            return nil
        }
        return Account(bytesRead: bytesRead,
                       publishedAgo: max(0, Date().timeIntervalSince(written)))
    }
}
