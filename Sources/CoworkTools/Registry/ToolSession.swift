import CoworkContract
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
  let configuration: ConfigurationNotice
  let failures: any FailureReporting
  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#answered
  let instructions: String
  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#answered

  init(
    daemon: any DaemonCalling,
    hello: SessionHello,
    acknowledgingRenderedMessages: Bool,
    namingWaitingWorkers: Bool = false,
    resolvingTasks tasks: (any TaskResolving)? = nil,
    failures: any FailureReporting = SessionFailureLines(),
    instructions: String = SessionInstructions.caller,
  ) {
    self.failures = failures
    self.instructions = instructions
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
    configuration = ConfigurationNotice(daemon: daemon)
    diagnostics = SessionDiagnostics(
      daemon: daemon,
      session: hello.origin.session,
      configuration: configuration,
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

  func noticed() async -> [any DiagnosticReporting] {
    await configuration.unsaid()
  }
}
