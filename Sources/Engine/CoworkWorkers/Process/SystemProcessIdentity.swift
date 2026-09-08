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
}
