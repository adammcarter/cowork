/// What a machine may spend keeping what its workers said.
///
/// Three numbers, because they are three different resources and none of them
/// can stand in for the others:
///
/// ```
///   liveBytesPerSource   what ONE channel may hold in memory while it runs
///   liveBytesTotal       what every live capture on this machine may hold
///                        between them — a per-source bound times an unbounded
///                        dispatch count is not a process bound (obligation 7)
///   sealedBytesTotal     what the sealed generations may occupy on the disk
///   liveMirrorBytesPerSource
///                        what one live mirror channel may retain on disk
///   liveMirrorBytesTotal what every live mirror may retain on disk
///   ttlSeconds           how long a sealed generation may stay on it
/// ```
///
/// Three of them are about SIZE and the fourth is about TIME, and they are in
/// one table because they bound one thing between them: what a machine spends
/// on transcripts. Neither can stand in for the other — a root under its
/// ceiling still keeps a transcript from last year, and an age alone lets a
/// busy afternoon fill a disk.
///
/// They are refused at load rather than clamped, for the reason a row's ceiling
/// is: a user who wrote zero meant something, and cowork guessing which would
/// leave them running under a limit nobody chose (ADR 019 clause 9).
public struct RetentionBudget: Equatable, Sendable {
    /// The most one channel's ring may hold, in bytes.
    public let liveBytesPerSource: Int
    /// The most every live ring on this machine may hold between them.
    public let liveBytesTotal: Int
    /// The most the sealed generations may occupy on the disk.
    public let sealedBytesTotal: Int
    /// The most one live mirror channel may retain on disk. Zero deliberately
    /// disables the mirror rather than turning its bound into no bound.
    public let liveMirrorBytesPerSource: Int
    /// The total commitment available to all live mirror channels on disk.
    public let liveMirrorBytesTotal: Int
    /// How long a sealed transcript may stay on the disk, in seconds. Ninety
    /// days when the file names none.
    ///
    /// **Two things it does not promise, said here rather than implied**,
    /// because the alternative is a key that reads as a promise the code cannot
    /// keep:
    ///
    /// ```
    ///   BEST EFFORT ON THIS MACHINE'S CLOCK   a badly wrong clock could delete
    ///                                         something recent, and cowork
    ///                                         cannot detect that.
    ///   NO DEADLINE                           nothing wakes up. the sweep runs
    ///                                         when work happens — at a seal,
    ///                                         and at a startup — so a records
    ///                                         root nobody touches never
    ///                                         expires.
    /// ```
    ///
    /// It reaches only the TRANSCRIPT. What a dispatch was, when it ran, which
    /// backend took it and how it ended survives for ever; `output` answers
    /// `purged` / `generation_deleted` afterwards, in the words it already uses
    /// when the quota reclaims something.
    public let ttlSeconds: Int

    public init(liveBytesPerSource: Int, liveBytesTotal: Int, sealedBytesTotal: Int,
                liveMirrorBytesPerSource: Int? = nil, liveMirrorBytesTotal: Int = 256 << 20,
                ttlSeconds: Int = RetentionBudget.standingAgeSeconds) {
        self.liveBytesPerSource = liveBytesPerSource
        self.liveBytesTotal = liveBytesTotal
        self.sealedBytesTotal = sealedBytesTotal
        self.liveMirrorBytesPerSource = liveMirrorBytesPerSource ?? liveBytesPerSource
        self.liveMirrorBytesTotal = liveMirrorBytesTotal
        self.ttlSeconds = ttlSeconds
    }

    /// Ninety days, written out. What a machine that named no age runs under —
    /// a machine that made no choice, never one that chose to keep every
    /// transcript for ever.
    public static let standingAgeSeconds = 7_776_000

    /// What a machine with no `[retention]` table runs under.
    ///
    /// A number rather than no bound at all, and a number rather than the two
    /// thousand bytes `status` keeps: the whole reason `output` exists is that
    /// the status budget is the wrong two thousand bytes for a worker that
    /// emits fifty megabytes and fails.
    public static let `default` = RetentionBudget(liveBytesPerSource: 1 << 20,
                                                  liveBytesTotal: 64 << 20,
                                                  sealedBytesTotal: 1 << 30,
                                                  ttlSeconds: standingAgeSeconds)

    /// The keys naming a number of BYTES, read and refused as one rule.
    static let byteKeys: Set<String> = [
        "live_bytes_per_source", "live_bytes_total", "sealed_bytes_total",
        "live_mirror_bytes_per_source", "live_mirror_bytes_total",
    ]

    /// The key naming a number of SECONDS. Its own name here rather than a
    /// fourth entry in `byteKeys`, so a value refused for its shape can say
    /// which unit it was wanted in.
    static let ageKey = "ttl_seconds"

    /// The keys the `[retention]` table may hold, and nothing else. A misspelt
    /// budget takes effect as silence, which is the exact failure a closed
    /// schema exists to prevent — and here it would take effect as an unbounded
    /// one, or as a misspelt AGE taking effect as the standing ninety days.
    static let keys: Set<String> = byteKeys.union([ageKey])
}
