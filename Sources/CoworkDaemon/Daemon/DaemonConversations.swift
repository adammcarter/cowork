import CoworkConfig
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
        result: .malformed("invalid request"),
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
    } catch { result = .conversationRefused(error) }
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
      let launchReply = LaunchReplyConnection()
      guard await start(next.request, as: next.row, from: hello, through: launcher, on: launchReply)
      else { return await .unavailable(launchReply.refusal ?? "launchRefused") }
      return .followedUp(next.request.id)
    default: throw .invalidInput
    }
  }

  // @use-case:end backends.allowed-models.only-allowed-cli-models-are-admitted#resume

  @discardableResult
  func start(
    _ request: LaunchRequest,
    as row: String,
    from hello: SessionHello,
    through launcher: any Launching,
    on connection: any SessionConnection,
  ) async -> Bool {
    let session = hello.origin.session
    if let refusal = await attachments.reserve(request.id, session: session) {
      await connection.say(.refused(message: refusal, status: 75))
      return false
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
      return true
    } catch {
      await ownership.release(request.id)
      await attachments.launchRefused(request.id)
      await connection.say(.refused(message: "cowork launch refused: \(error)", status: 75))
      return false
    }
  }
}
