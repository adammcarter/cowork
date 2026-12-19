import CoworkContract
import CoworkRecords

/// The process group one dispatch's workers were started in, named by its
/// leader and by when that leader was born.
///
/// The birth time is not decoration. A group identifier is a pid, the kernel
/// reuses pids, and by the time a survey runs the leader has usually been
/// reaped — so the number may already belong to somebody else's brand new
/// process group. Membership is trusted only while the number still means what
/// it meant at spawn.
public struct ProcessGroup: Equatable, Sendable {
  public let leader: Int32
  /// The leader's kernel birth time, or nil when it could not be read at
  /// spawn — in which case group membership is never trusted.
  public let started: ProcessStartTime?

  public init(leader: Int32, started: ProcessStartTime?) {
    self.leader = leader
    self.started = started
  }
}
