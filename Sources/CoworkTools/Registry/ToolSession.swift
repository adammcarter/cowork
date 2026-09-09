import CoworkDaemon
import CoworkMCP
import CoworkToolKit

struct ToolSession: SessionHosting {
  let daemon: any DaemonCalling
  let hello: SessionHello
  let acknowledgingRenderedMessages: Bool
  let resources: TranscriptResources
  let diagnostics: SessionDiagnostics

  init(daemon: any DaemonCalling, hello: SessionHello, acknowledgingRenderedMessages: Bool) {
    self.daemon = daemon
    self.hello = hello
    self.acknowledgingRenderedMessages = acknowledgingRenderedMessages
    resources = TranscriptResources(daemon: daemon, session: hello.origin.session)
    diagnostics = SessionDiagnostics(daemon: daemon, session: hello.origin.session)
  }

  var serverInfo: JSON {
    ["name": "cowork", "version": "0.2.0"]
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
