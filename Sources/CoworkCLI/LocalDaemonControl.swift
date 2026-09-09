import CoworkRecords
import Darwin

actor LocalDaemonControl: DaemonControlling {
  private var identities: [Int32: ProcessStartTime] = [:]
  func process(at configuration: String) throws -> Int32? {
    guard let descriptor = try UnixConnecting().open(configuration: configuration)
    else { return nil }
    defer { close(descriptor) }
    var pid: Int32 = 0
    var size = socklen_t(MemoryLayout<Int32>.size)
    guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 1 else {
      throw BinaryFailure(message: "cowork: cannot identify daemon socket peer", status: 74)
    }
    guard let info = inspect(pid), info.pbi_uid == geteuid() else {
      throw BinaryFailure(message: "cowork: cannot verify daemon identity", status: 74)
    }
    identities[pid] = ProcessStartTime(
      seconds: info.pbi_start_tvsec,
      microseconds: info.pbi_start_tvusec,
    )
    return pid
  }

  func signal(_ process: Int32) throws {
    guard alive(process) else { return }
    guard kill(process, SIGTERM) == 0 || errno == ESRCH else {
      throw BinaryFailure(message: "cowork: cannot signal daemon: errno \(errno)", status: 74)
    }
  }

  func alive(_ process: Int32) -> Bool {
    guard let info = inspect(process), info.pbi_status != SZOMB else { return false }
    return identities[process] == ProcessStartTime(
      seconds: info.pbi_start_tvsec,
      microseconds: info.pbi_start_tvusec,
    )
  }

  private func inspect(_ pid: Int32) -> proc_bsdinfo? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return info
  }
}
