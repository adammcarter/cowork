import CoworkDaemon
import CoworkMCP
import CoworkToolKit

struct ToolSession: SessionHosting {
  let daemon: any DaemonCalling
  let hello: SessionHello
  let acknowledgingRenderedMessages: Bool
  /// Only a session that STARTED workers can have any waiting on it: a worker's
  /// own session is not a caller, and telling it about its siblings would be a
  /// claim about work it cannot act on.
  let waiting: WaitingWorkers?
  let resources: TranscriptResources
  let diagnostics: SessionDiagnostics

  init(
    daemon: any DaemonCalling,
    hello: SessionHello,
    acknowledgingRenderedMessages: Bool,
    namingWaitingWorkers: Bool = false,
  ) {
    self.daemon = daemon
    self.hello = hello
    self.acknowledgingRenderedMessages = acknowledgingRenderedMessages
    waiting = namingWaitingWorkers
      ? WaitingWorkers(daemon: daemon, session: hello.origin.session) : nil
    resources = TranscriptResources(daemon: daemon, session: hello.origin.session)
    diagnostics = SessionDiagnostics(daemon: daemon, session: hello.origin.session)
  }

  var serverInfo: JSON {
    ["name": "cowork", "version": .string(CoworkVersion.current)]
  }

  var logger: String {
    "cowork"
  }

  var introductionFailure: String {
    "Daemon introduction failed"
  }

  var templates: JSON {
    resources.templates
  }

  func list(_ params: JSON, id: RPCID) async -> JSON {
    await resources.list(params, id: id)
  }

  func read(_ params: JSON, id: RPCID) async -> JSON {
    await resources.read(params, id: id)
  }

  func sample() async -> [any DiagnosticReporting] {
    await diagnostics.sample()
  }
}
