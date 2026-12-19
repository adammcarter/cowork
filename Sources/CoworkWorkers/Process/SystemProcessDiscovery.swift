import CoworkContract
import CoworkRecords
import Darwin
import Foundation

/// The real one: `proc_listallpids`, `proc_pidinfo(PROC_PIDTBSDINFO)` and
/// `sysctl KERN_PROCARGS2`.
///
/// The zombie semantics hold through this seam with no extra work:
/// `proc_pidinfo(PROC_PIDTBSDINFO)` fails for an un-reaped corpse while the
/// corpse still appears in `proc_listallpids` and still answers `kill(pid, 0)`.
/// So a corpse has no identity, and a survey running while the dispatch's own
/// leader is one reads it as gone.
public struct SystemProcessDiscovery: ProcessDiscovering {
  /// The kernel would not answer the scan. Thrown rather than swallowed
  /// because a survey that could not look must conclude `fault`, never a clean
  /// nobody earned.
  public struct ScanFailed: Error, Sendable {
    public let code: Int32

    package init(code: Int32) {
      self.code = code
    }
  }

  public init() {}

  public func livePIDs() async throws -> [Int32] {
    // `proc_listallpids` answers with a COUNT of pids, so index the buffer by
    // its return value rather than by the buffer's own length.
    let expected = proc_listallpids(nil, 0)
    guard expected > 0 else { throw ScanFailed(code: errno) }
    // Headroom over the probe, for processes born between the size ask and the
    // read. A table that outgrows even that fails the scan loudly rather than
    // returning a truncated world as though it were whole.
    var pids = [Int32](repeating: 0, count: Int(expected) * 2 + 16)
    let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
    guard filled > 0 else { throw ScanFailed(code: errno) }
    // Zero entries are padding, not processes.
    return pids[0 ..< Int(filled)].filter { $0 > 0 }
  }

  public func identity(of pid: Int32) -> ProcessIdentity? {
    guard pid > 1 else { return nil }
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    // A short read is no read: an identity assembled from half a struct would
    // carry a start time nobody reported.
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    // Measured unreachable — the call above already fails for a corpse — and
    // kept because it can only err in the safe direction.
    guard info.pbi_status != UInt32(SZOMB) else { return nil }
    return ProcessIdentity(
      started: ProcessStartTime(
        seconds: info.pbi_start_tvsec,
        microseconds: info.pbi_start_tvusec,
      ),
      // Kernel process identifiers are unsigned struct fields while Darwin
      // exposes pid_t as signed: bit-preserving, never a narrowing conversion.
      group: Int32(bitPattern: info.pbi_pgid),
    )
  }

  public func mark(of pid: Int32) -> DispatchMark {
    // KERN_PROCARGS2: a four-byte argc, the exec path, then NUL-separated
    // argument and environment strings. The mark is an environment entry,
    // found by scanning every token for the reserved key.
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var length = 0
    guard sysctl(&mib, 3, nil, &length, nil, 0) == 0,
          length > MemoryLayout<Int32>.size
    else { return .unreadable }
    var buffer = [UInt8](repeating: 0, count: length)
    guard sysctl(&mib, 3, &buffer, &length, nil, 0) == 0 else { return .unreadable }
    // The second call may shrink `length`. A reply too short to hold even the
    // leading argc is one this search could not read, never a trap.
    let end = min(length, buffer.count)
    guard end > MemoryLayout<Int32>.size else { return .unreadable }
    let key = Array("\(Self.markVariable)=".utf8)
    for token in buffer[MemoryLayout<Int32>.size ..< end].split(separator: 0)
      where token.starts(with: key)
    {
      // The WHOLE value: the survey's match is exact, so what travels out of
      // here is everything after the `=`, never a prefix of it.
      let value = String(decoding: token.dropFirst(key.count), as: UTF8.self)
      guard let id = DispatchID(value) else { return .unreadable }
      return .marked(id)
    }
    return .unmarked
  }

  public func signalIdentified(_ pid: Int32, _ signal: Int32) -> Int32 {
    // Individual and immediate: the caller has just verified this identity, and
    // a group signal here would trust group ownership it already called
    // uncertain.
    kill(pid, signal)
  }

  /// The environment variable every worker is launched with, and the only mark
  /// this search reads. Named here rather than inlined so the launcher and the
  /// survey cannot drift apart silently.
  static let markVariable = "COWORK_DISPATCH_ID"
}
