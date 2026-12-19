import CoworkDaemon

/// The daemon's own log kept in memory, line by line: the real log, with a
/// list where stderr would be.
public actor MemoryDaemonLog: DaemonLogWriting {
  public private(set) var lines: [String] = []

  public init() {}

  public func write(line: String) {
    lines.append(line)
  }
}
