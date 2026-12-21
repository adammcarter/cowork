import CoworkToolKit
internal import MCP

// @use-case:tools.sdk-session.the-official-sdk-serves-every-tool-answer-and-refusal#session
/// One session answered by the SDK's `Server`, serving cowork's own handlers.
actor SDKSession: ToolServing {
  private let transport: ChannelTransport
  let host: any SessionHosting
  private let handlers: [any ToolHandling]
  let reporter: DiagnosticReporter
  let clock: any Clock<Duration>
  let statusLines = TaskStatusLines()
  private let opening: [any DiagnosticReporting]
  private var introduction: Task<Void, any Error>?
  private var ran = false
  // @use-case:tools.sdk-session.the-session-names-its-client-once#latch
  private var isClientIdentified = false
  // @use-case:end tools.sdk-session.the-session-names-its-client-once#latch

  init(
    transport: ChannelTransport,
    host: any SessionHosting,
    handlers: [any ToolHandling],
    diagnostics: any DiagnosticWriting,
    opening: [any DiagnosticReporting],
    clock: any Clock<Duration>,
  ) {
    self.transport = transport
    self.host = host
    self.handlers = handlers
    reporter = DiagnosticReporter(sampling: host, lines: diagnostics)
    self.opening = opening
    self.clock = clock
  }

  func run() async {
    guard !ran else { return }
    ran = true
    await reporter.announce(opening)

    let server = Server(
      // @use-case:tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#info
      info: Implementation(describing: host.serverInfo),
      // @use-case:end tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#info
      // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#discovered
      instructions: host.instructions,
      // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#discovered
      capabilities: Server.Capabilities(
        // @use-case:tools.sdk-session.a-transcript-address-offers-completions#advertised
        completions: Server.Capabilities.Completions(),
        // @use-case:end tools.sdk-session.a-transcript-address-offers-completions#advertised
        // @use-case:tools.sdk-session.a-new-transcript-is-announced#advertised
        // @use-case:tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#subscribe
        resources: Server.Capabilities.Resources(subscribe: true, listChanged: true),
        // @use-case:end tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#subscribe
        // @use-case:end tools.sdk-session.a-new-transcript-is-announced#advertised
        tools: Server.Capabilities.Tools(),
      ),
      // @use-case:tools.sdk-session.results-say-how-long-they-may-be-reused#constant-for-the-session
      configuration: Server.Configuration(
        protocolVersions: Version.stateless,
        cacheHints: Self.cacheHints,
      ),
      // @use-case:end tools.sdk-session.results-say-how-long-they-may-be-reused#constant-for-the-session
      // @use-case:tools.sdk-session.the-session-names-its-client-once#hook
      // Every request the SDK dispatches passes here, its own discovery as
      // much as a tool call; it only listens, and never refuses.
      admissionCheck: { [self] context in
        await identify(context)
      },
      // @use-case:end tools.sdk-session.the-session-names-its-client-once#hook
    )
    await serveTasks(on: server)
    for handler in handlers {
      var tool = Tool(serving: handler)
      if handler is any TaskAdmitting {
        tool.execution = .taskRequired
      }
      await server.addTool(tool) { [self] arguments, context in
        await call(
          handler,
          arguments: arguments,
          context: context,
          server: server,
        )
      }
    }

    await serveResources(on: server)
    // @use-case:tools.sdk-session.a-transcript-address-offers-completions#served
    await serveCompletions(on: server)
    // @use-case:end tools.sdk-session.a-transcript-address-offers-completions#served
    // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#after-resources
    await serveSkills(on: server)
    // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#after-resources

    _ = introduce()
    do {
      try await server.start(transport: transport)
      try await server.waitUntilFinished()
    } catch {
      // A transport that could not start, or a loop that ended in error, ends
      // the session the same way end of input does.
    }
    await server.stop()
    introduction?.cancel()
    await host.close()
    await transport.letGo()
  }

  private func call(
    _ handler: any ToolHandling,
    arguments: [String: Value],
    context: Server.HandlerContext,
    server: Server,
  ) async -> CallTool.Result {
    do {
      try await introduce().value
    } catch {
      return CallTool.Result(
        rendered: ToolResult(said: host.introductionFailure).value,
      )
    }

    if let admitting = handler as? any TaskAdmitting {
      return await start(
        admitting,
        arguments: arguments,
        context: context,
        server: server,
      )
    }

    let progress = CallProgress(context: context)
    await progress.begin()
    let result = await handler.call(
      arguments: .object(arguments.mapValues { JSON(value: $0) }),
      progress: progress,
    )
    if !Task.isCancelled {
      await progress.end()
    }

    // @use-case:tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#directives
    return await said(host.withDirectives(result, tool: handler.name))
    // @use-case:end tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#directives
  }

  /// An answer, once whatever the session noticed while composing it is said.
  func said(_ rendered: JSON) async -> CallTool.Result {
    await reporter.announce(host.noticed())
    return CallTool.Result(rendered: rendered)
  }

  // @use-case:tools.sdk-session.the-session-names-its-client-once#identify
  /// Says the client once, from the first request that names it. The flag is
  /// set before the line is said, so two first requests cannot both say it.
  private func identify(_ context: Server.HandlerContext) async {
    guard !isClientIdentified, let client = context.clientInfo else { return }
    isClientIdentified = true
    let extensions = context.clientCapabilities?.extensions ?? [:]
    await reporter.announce([
      ClientIdentified(
        name: client.name,
        version: client.version,
        isDeclaringTasks: extensions[ExtensionID.tasks] != nil,
      ),
    ])
  }

  // @use-case:end tools.sdk-session.the-session-names-its-client-once#identify

  /// The daemon is attached once, when the session starts, and every call
  /// waits on that one attachment.
  func introduce() -> Task<Void, any Error> {
    if let introduction {
      return introduction
    }
    let host = host
    let attaching = Task {
      try await host.introduce()
    }
    introduction = attaching
    return attaching
  }
}

// @use-case:end tools.sdk-session.the-official-sdk-serves-every-tool-answer-and-refusal#session

// @use-case:tools.sdk-session.results-say-how-long-they-may-be-reused#constant-for-the-session
extension SDKSession {
  /// How long a client may reuse what cannot change while a session lasts.
  static let unchangingResultLifetime: Duration = .seconds(3600)

  /// The tool list, the template list and discovery are fixed for a session's
  /// life, so this client may reuse them. Anything not named here, the
  /// transcript listing above all, keeps the SDK's default: stale at once.
  static let cacheHints: [String: CacheHint] = {
    let unchanging = CacheHint(timeToLive: unchangingResultLifetime, scope: .private)
    return [
      ListTools.name: unchanging,
      ListResourceTemplates.name: unchanging,
      DiscoverServer.name: unchanging,
    ]
  }()
}

// @use-case:end tools.sdk-session.results-say-how-long-they-may-be-reused#constant-for-the-session
