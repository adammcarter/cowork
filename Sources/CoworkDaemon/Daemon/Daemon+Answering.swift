import CoworkBackends
import CoworkConfig
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers
import Foundation

extension Daemon {
  func serveRequests(
    _ connection: any SessionConnection,
    hello: SessionHello,
    launcher: any Launching,
    source: any ConfigurationDescribing,
    roles: RoleSnapshot,
  ) async {
    let registry: any RegistryAnswering = WaitFailureSaying(
      inner: RegistryReader(
        ledger: ledger(records: records),
        waits: waits,
        failures: failures,
      ),
      failures: failures,
    )
    let pending = PendingRequests()
    for await ask in await connection.asks() {
      switch ask {
      case .status, .list, .tags, .wait:
        await pending.start(ask, through: registry, on: connection)
      case let .sessionRoles(request):
        let result: RegistryResult = RegistryInput.valid(ask)
          ? .sessionRoles(roles) : await say(DaemonRefusal.requestMalformed("invalid request"))
        try? await connection.reply(SessionAnswer(request: request, result: result))
      case .startCorrelated, .cancelCorrelated, .output, .backends, .backendModels, .backendProve,
           .stopTask:
        await answerToolAsk(ask, from: hello, source: source, launcher: launcher, on: connection)
      case .start, .cancel, .declare, .conversation, .conversationStatus, .showed, .followUp:
        await answer(ask, from: hello, source: source, through: launcher, on: connection)
      case .noteTask, .readTask, .endTask:
        await answerTaskAsk(ask, from: hello, on: connection)
      case let .retireIfAlone(request):
        let result: RegistryResult = RegistryInput.valid(ask)
          ? await retireIfAlone() : await say(DaemonRefusal.requestMalformed("invalid request"))
        try? await connection.reply(SessionAnswer(request: request, result: result))
      }
    }
    await pending.close()
    await registry.close()
  }

  private func answer(
    _ ask: SessionAsk,
    from hello: SessionHello,
    source: any ConfigurationDescribing,
    through launcher: any Launching,
    on connection: any SessionConnection,
  ) async {
    switch ask {
    case .sessionRoles, .startCorrelated, .cancelCorrelated, .output, .backends, .backendModels,
         .backendProve,
         .status, .list, .tags, .wait, .noteTask, .readTask, .endTask, .stopTask, .retireIfAlone:
      break
    case .declare, .conversation, .conversationStatus, .showed, .followUp:
      await answerConversation(ask, from: hello, source: source, through: launcher, on: connection)
    case let .start(request, row):
      guard let refusal = await start(request, as: row, from: hello, through: launcher) else {
        return
      }
      await writeDown(refusal)
      await connection.say(.refused(
        message: "cowork launch refused: \(refusal.word.text)",
        status: 75,
      ))
    case let .cancel(id):
      /// A session may only cancel work of its own. Nothing is said back about
      /// somebody else's: it is not this session's to know about.
      guard let held = await attachments.holding(id),
            held.session == hello.origin.session else { return }
      await attachments.launchComplete(id)
      guard let ready = await attachments.holding(id) else { return }
      await ready.handle?.cancel()
      if let handle = ready.handle {
        await finish(handle)
      } else {
        await finished(id)
      }
    }
  }

  func finished(_ id: DispatchID) async {
    await conversationService.detach(id)
    await ownership.release(id)
    await attachments.finished(id)
  }

  /// The credentials THIS session's workers resolve against: the file beside
  /// the configuration first, then the shell that session came from. Which
  /// shell started the DAEMON never decides which key a session's worker gets.
  func backendService(for hello: SessionHello) -> any BackendServing {
    backends ?? backendServices(
      programs: backendPrograms,
      credentials: credentials(for: hello),
      clock: clock,
    )
  }

  func credentials(for hello: SessionHello) -> any Credentials {
    ResolvedCredentials(file: credentialFile, environment: hello.environment)
  }
}
