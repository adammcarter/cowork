import CoworkConfig
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers

extension Daemon {
  func answerConversation(
    _ ask: SessionAsk,
    from hello: SessionHello,
    source: any ConfigurationDescribing,
    through launcher: any Launching,
    on connection: any SessionConnection,
  ) async {
    guard let request = RegistryInput.request(ask) else { return }
    guard RegistryInput.valid(ask) else {
      try? await connection.reply(SessionAnswer(
        request: request,
        result: say(DaemonRefusal.requestMalformed("invalid request")),
      ))
      return
    }
    let result: RegistryResult
    do {
      result = try await conversationResult(
        ask,
        from: hello,
        source: source,
        through: launcher,
        on: connection,
      )
    } catch {
      result = if case let .backendChanged(transition, moved) = error {
        .backendChanged(transition, moved)
      } else {
        await say(error)
      }
    }
    try? await connection.reply(SessionAnswer(request: request, result: result))
  }

  // @use-case:backends.allowed-models.only-allowed-cli-models-are-admitted#resume
  private func conversationResult(
    _ ask: SessionAsk,
    from hello: SessionHello,
    source: any ConfigurationDescribing,
    through launcher: any Launching,
    on connection: any SessionConnection,
  )
    async throws(ConversationFailure) -> RegistryResult
  {
    switch ask {
    case let .declare(_, id, report):
      return try await .conversation(conversationService.perform(.declare(report), for: id))
    case let .conversation(_, id, command):
      return try await .conversation(conversationService.perform(command, for: id))
    case let .conversationStatus(_, id):
      return try await .conversationStatus(conversationService.view(
        id,
        caller: hello.origin.session,
      ))
    case let .showed(_, id, count):
      try await conversationService.showedTheCaller(id, count: count, caller: hello.origin.session)
      return try await .conversationStatus(conversationService.view(
        id,
        caller: hello.origin.session,
      ))
    case let .followUp(_, predecessor, launch):
      let next = try await records.followUp(
        predecessor,
        request: launch,
        configuration: source,
        fingerprints: fingerprinter(for: hello),
        allowUnproven: launch.requireProvenInheritance != true,
      )
      if let refusal = await start(next.request, as: next.row, from: hello, through: launcher) {
        return await say(refusal)
      }
      return .followedUp(next.request.id)
    default: throw .invalidInput
    }
  }

  // @use-case:end backends.allowed-models.only-allowed-cli-models-are-admitted#resume

  /// Launches the request, or says why not: the typed failure, so its word
  /// crosses and its detail is written where only the daemon's log keeps it.
  func start(
    _ request: LaunchRequest,
    as row: String,
    from hello: SessionHello,
    through launcher: any Launching,
  ) async -> (any FailureNaming)? {
    let session = hello.origin.session
    if let refusal = await attachments.reserve(request.id, session: session) {
      return refusal
    }
    do {
      try await ownership.claim(request.id)
      let handle = try await launcher.launch(SessionStamp(hello: hello).request(request), as: row)
      if request.conversation == .streamJSON, let input = handle as? any ConversationInput {
        await conversationService.attach(input, to: request.id)
      }
      await attachments.launched(HeldDispatch(
        id: request.id,
        session: session,
        handle: handle,
        attached: handle.attachment == .attached,
      ))
      Task { await finish(handle) }
      return nil
    } catch {
      await ownership.release(request.id)
      await attachments.launchRefused(request.id)
      return UnwordedFailure.naming(error)
    }
  }
}
