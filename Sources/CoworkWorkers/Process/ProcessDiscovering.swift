/// The kernel calls survivor discovery is made of, behind something a test can
/// drive — the same shape, and for the same reason, as `ProcessSpawning`.
///
/// Four verbs and no policy. Which processes count as one dispatch's, when a
/// rescan is owed, and what the verdict is belong to the survey; this only
/// observes and delivers.
///
/// **The liveness contract is `identity(of:)`, never `kill(pid, 0)`.** A
/// signal-zero probe reports an un-reaped zombie as alive, and the survey runs
/// precisely while the dispatch's own leader is a corpse — judged by
/// signal-zero, every dispatch would fault on its own remains. `nil` from
/// `identity(of:)` means gone: exited, reaped, or an un-reaped corpse that is
/// nobody's survivor.
public protocol ProcessDiscovering: Sendable {
  /// Every pid alive right now, freshly asked of the kernel. A survey that
  /// re-reads an earlier answer is judging the world by a stale list, which is
  /// how a process born between two scans gets cleared without being seen.
  func livePIDs() async throws -> [Int32]
  /// This process's identity, or `nil` for one that is gone.
  func identity(of pid: Int32) -> ProcessIdentity?
  /// Whether this process carries cowork's exec-time dispatch mark.
  func mark(of pid: Int32) -> DispatchMark
  /// Signal one process whose identity has just been verified. Individual by
  /// design: a group signal here would trust group ownership the caller has
  /// already decided is uncertain.
  func signalIdentified(_ pid: Int32, _ signal: Int32) -> Int32
}
