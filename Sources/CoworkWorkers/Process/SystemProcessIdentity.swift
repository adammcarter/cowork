import CoworkContract
import CoworkRecords
import Darwin

public struct SystemProcessIdentity: ProcessIdentifying {
  public init() {}

  public func startTime(of pid: Int32) -> ProcessStartTime? {
    guard pid > 1 else { return nil }
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return ProcessStartTime(seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
  }

  /// Only the kernel's "no such process" proves absence. A pid this user may
  /// not signal is held by somebody, and a zombie still holds its pid.
  public func isAbsent(_ pid: Int32) -> Bool {
    guard pid > 1 else { return false }
    return kill(pid, 0) == -1 && errno == ESRCH
  }
}
