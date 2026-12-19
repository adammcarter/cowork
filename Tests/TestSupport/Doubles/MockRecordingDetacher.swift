import CoworkDaemon
import CoworkTransport
import Foundation

/// `Detaching` that detaches nothing.
///
/// It answers what a real detach would have and records that it was asked —
/// because the one thing a test must not do is call the real `setsid` and
/// `chdir`, which would take the test runner's own session and working
/// directory with them. The pid file it writes is REAL, so the rule about what
/// is written down is proved on the same bytes for both adopters.
public actor MockRecordingDetacher: Detaching {
  public private(set) var sessionsTaken = 0
  public private(set) var directoriesLeft = 0
  /// Every path it was asked to write the serving process to, in order.
  public private(set) var pidPaths: [String] = []
  /// Every path it was asked to take the note back from, in order.
  public private(set) var withdrawnPaths: [String] = []

  private let session: Int32
  private let destination: String
  private let serving: Int32
  private let refusal: DetachRefusal?
  private let journal: DaemonJournal?

  public init(
    session: Int32 = 4242,
    leavingFor destination: String = "/",
    serving: Int32 = 4242,
    refusing refusal: DetachRefusal? = nil,
    journal: DaemonJournal? = nil,
  ) {
    self.session = session
    self.destination = destination
    self.serving = serving
    self.refusal = refusal
    self.journal = journal
  }

  public func takeOwnSession() async -> Int32 {
    sessionsTaken += 1
    await journal?.note("detach")
    return session
  }

  public func leaveStartingDirectory() async -> String {
    directoriesLeft += 1
    return destination
  }

  public func recordServingProcess(at path: String) async throws(DetachRefusal) -> Int32 {
    pidPaths.append(path)
    if let refusal {
      throw refusal
    }
    do {
      try FileManager.default.createDirectory(
        at: URL(filePath: path).deletingLastPathComponent(),
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700],
      )
      try "\(serving)\n".write(toFile: path, atomically: true, encoding: .utf8)
    } catch {
      throw .couldNotSayWhoIsServing(path: path, reason: "\(error)")
    }
    await journal?.note("pid")
    return serving
  }

  public func withdrawServingProcess(at path: String) async {
    withdrawnPaths.append(path)
    let written = try? String(contentsOfFile: path, encoding: .utf8)
    if written?.trimmingCharacters(in: .whitespacesAndNewlines) == "\(serving)" {
      try? FileManager.default.removeItem(atPath: path)
    }
    await journal?.note("unpid")
  }
}
