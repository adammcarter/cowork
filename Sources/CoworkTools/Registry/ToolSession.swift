import CoworkDaemon
import CoworkFailures
import CoworkMCP
import CoworkToolKit

struct ToolSession: SessionHosting, FailureRefusing {
  let daemon: any DaemonCalling
  let hello: SessionHello
  let acknowledgingRenderedMessages: Bool
  /// Only a session that STARTED workers can have any waiting on it: a worker's
  /// own session is not a caller, and telling it about its siblings would be a
  /// claim about work it cannot act on.
  let waiting: WaitingWorkers?
  let resources: TranscriptResources
  let diagnostics: SessionDiagnostics
  let failures: any FailureReporting

  init(
    daemon: any DaemonCalling,
    hello: SessionHello,
    acknowledgingRenderedMessages: Bool,
    namingWaitingWorkers: Bool = false,
    resolvingTasks tasks: (any TaskResolving)? = nil,
    rolesReported: Bool = false,
    failures: any FailureReporting = SessionFailureLines(),
  ) {
    self.failures = failures
    self.daemon = daemon
    self.hello = hello
    self.acknowledgingRenderedMessages = acknowledgingRenderedMessages
    waiting = namingWaitingWorkers
      ? WaitingWorkers(daemon: daemon, session: hello.origin.session) : nil
    resources = TranscriptResources(
      daemon: daemon,
      session: hello.origin.session,
      tasks: tasks,
      failures: failures,
    )
    diagnostics = SessionDiagnostics(
      daemon: daemon,
      session: hello.origin.session,
      rolesReported: rolesReported,
    )
  }

  var serverInfo: JSON {
    ["name": "cowork", "version": .string(CoworkVersion.current)]
  }

  var introductionFailure: SaidFailure {
    SessionFailure.introductionFailed("").said
  }

  var templates: JSON {
    resources.templates
  }

  func list(cursor: JSON?) async throws(ResourceRefusal) -> JSON {
    try await resources.list(cursor: cursor)
  }

  func read(uri: JSON) async throws(ResourceRefusal) -> JSON {
    try await resources.read(uri: uri)
  }

  func sample() async -> [any DiagnosticReporting] {
    await diagnostics.sample()
  }
}
