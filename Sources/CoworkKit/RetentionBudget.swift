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
/// ```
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

    public init(liveBytesPerSource: Int, liveBytesTotal: Int, sealedBytesTotal: Int) {
        self.liveBytesPerSource = liveBytesPerSource
        self.liveBytesTotal = liveBytesTotal
        self.sealedBytesTotal = sealedBytesTotal
    }

    /// What a machine with no `[retention]` table runs under.
    ///
    /// A number rather than no bound at all, and a number rather than the two
    /// thousand bytes `status` keeps: the whole reason `output` exists is that
    /// the status budget is the wrong two thousand bytes for a worker that
    /// emits fifty megabytes and fails.
    public static let `default` = RetentionBudget(liveBytesPerSource: 1 << 20,
                                                  liveBytesTotal: 64 << 20,
                                                  sealedBytesTotal: 1 << 30)

    /// The keys the `[retention]` table may hold, and nothing else. A misspelt
    /// budget takes effect as silence, which is the exact failure a closed
    /// schema exists to prevent — and here it would take effect as an unbounded
    /// one.
    static let keys: Set<String> = [
        "live_bytes_per_source", "live_bytes_total", "sealed_bytes_total",
    ]
}
