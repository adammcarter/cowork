import CoworkRecords
import CoworkTransport

/// WHO IS ON THE OTHER END, said once, as the first thing on a connection.
///
/// The daemon has no way to observe any of this for itself, and that is the
/// whole point: its own pid, working directory and environment are the
/// daemon's, and a record stamped from them would say every dispatch on the
/// machine came from one place. So the session — which holds its own stdio and
/// stands in its own process tree — states it, and the daemon stamps records
/// with what it was told.
///
/// **The environment travels whole.** It decides the lineage that separates one
/// session's dispatches from another's and the `env:NAME` credentials a backend
/// resolves. Sending a chosen subset would mean deciding, here, which of a
/// user's own variables their own worker is allowed to see — and getting that
/// list wrong is silent.
public struct SessionHello: Equatable, Sendable, Codable {
  /// The session's process id. Nothing is derived from the daemon's own.
  public let processID: Int32
  /// Where the session is. A worker whose ask names no workspace runs here.
  public let workingDirectory: String
  /// Whole, because the lineage and the credentials live in it.
  public let environment: [String: String]
  /// Where this session expects its records. A daemon serving a different root
  /// refuses BY NAME rather than quietly filing the session's work somewhere it
  /// will never look for it.
  public let recordsPath: String
  public let configurationPath: String
  /// WHICH BUILD the session is. Deliberately not a version string: every
  /// development build of a release carries the same version, so a version
  /// comparison would let a freshly installed binary attach to a daemon running
  /// the code it just replaced.
  public let build: String
  /// Where the connecting build lives. It is how a daemon tells a NEW INSTALL —
  /// a different build at the daemon's own path, which retires it — from a
  /// STRAY, which must not: a debug build run from a worktree against the
  /// machine's configuration retired the installed daemon under three hour-long
  /// workers on 2026-09-03, and every other session waited behind them.
  public let executablePath: String?
  /// The label this session found in one of the variables its configuration
  /// names, read on the session's own side so the session and the daemon file
  /// its work under one name. Absent from a hello written before it existed,
  /// and absent when no named variable held a usable label.
  public let lineage: String?

  /// The variable a session names itself by. Everything it dispatches shares
  /// this root, and it is how one session's work is told from another's.
  public static let lineageVariable = "COWORK_SESSION"
  /// The host program, as its own environment names it.
  public static let hostVariable = "COWORK_HOST"

  public init(
    processID: Int32,
    workingDirectory: String,
    environment: [String: String],
    recordsPath: String,
    configurationPath: String,
    build: String,
    executablePath: String? = nil,
    lineage: String? = nil,
  ) {
    self.processID = processID
    self.workingDirectory = workingDirectory
    self.environment = environment
    self.recordsPath = recordsPath
    self.configurationPath = configurationPath
    self.build = build
    self.executablePath = executablePath
    self.lineage = lineage
  }

  /// Whether the work is filed under a configured label rather than under
  /// `COWORK_SESSION` or the process.
  public var isLabelled: Bool {
    stated(Self.lineageVariable) == nil && SessionLabel.usable(lineage) != nil
  }

  /// Who this is, in the terms records are stamped with — taken from what the
  /// session said and from nothing else: `COWORK_SESSION` first, then the label
  /// a configured variable gave it. A session that names no lineage is
  /// filed under its own process, which is still its own and never the
  /// daemon's.
  public var origin: Origin {
    // @use-case:wire.hello.lineage-is-the-first-configured-name-the-session-states#filed-under-the-label
    Origin(
      session: stated(Self.lineageVariable) ?? SessionLabel.usable(lineage) ?? "pid-\(processID)",
      host: stated(Self.hostVariable),
    )
    // @use-case:end wire.hello.lineage-is-the-first-configured-name-the-session-states#filed-under-the-label
  }

  private func stated(_ name: String) -> String? {
    guard let value = environment[name], !value.isEmpty else { return nil }
    return value
  }
}
