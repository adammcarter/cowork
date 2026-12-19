import CoworkConfig
import CoworkContract
import CoworkFiles
import CoworkRecords
import Foundation

extension Launcher {
  /// The pure pieces, in order, and the files they call for. Throws the piece's
  /// own refusal, wrapped.
  func plan(
    _ row: any CLIDescribing,
    _ request: LaunchRequest,
  ) async throws(LaunchRefusal) -> LaunchPlan {
    try demandAnAbsoluteImage(row)
    try demandTheAdmittedImage(row)
    let values = tokens(request)

    let servers: ToolServerHandover
    do {
      servers = try ToolServerResolver(
        coworkExecutable: coworkExecutable,
        builtInEnvironment: childEnvironment(request.id),
      ).resolve(
        request.toolServers,
        for: row,
        declared: configuration.servers,
        values: values,
        carrier: carrier(row, request),
      )
    } catch { throw .toolServers(error) }
    // The rule names the talk-back tools only to a worker that was handed them.
    let request = addressed(request, to: row, talksBack: servers.talksBack)
    let invocation: Invocation
    let asked = request.invocationForLaunch
    do { invocation = try InvocationBuilder().build(
      row,
      for: asked,
      session: request.conversation != nil ? row.session : nil,
    ) } catch {
      throw .invocation(error)
    }
    let environment: WorkerEnvironment
    do {
      environment = try EnvironmentBuilder(credentials: credentials).build(
        for: row,
        providers: configuration.providers,
        fronting: request.provider,
        values: values,
      )
    } catch { throw .environment(error) }

    return try await materialize(
      invocation,
      environment,
      row: row,
      servers: servers,
      request: request,
    )
  }

  /// An ACP session is handed its servers in `session/new`; every other
  /// launch by the row's own flags or file.
  func carrier(_ row: any CLIDescribing, _ request: LaunchRequest) -> ToolServerCarrier {
    request.conversation != nil && speaksACP(row)
      ? .sessionHandshake
      : .row(workspaceProvisioned: request.workspaceProvisioned)
  }

  func speaksACP(_ row: any CLIDescribing) -> Bool {
    row.session?.protocolName == .acp || row.session?.driver == "acp"
  }

  /// The row's executable is a PATHNAME, before anything is provisioned or
  /// written — never a name a search path or a working directory resolves.
  ///
  /// A workspace is caller-selected and says nothing about what may run in it,
  /// so a repository carrying an ordinary executable file named after the
  /// configured agent must never become the worker. The loader refuses such a
  /// row already; this is the second of the two guards, because the launcher
  /// takes any row description and not only a loaded one, and because the
  /// refusal has to be the caller's CONFIGURATION to fix rather than a kernel
  /// error from a spawn that was allowed to proceed.
  func demandAnAbsoluteImage(_ row: any CLIDescribing) throws(LaunchRefusal) {
    let path = ExecutableImage.expandingHome(row.executable)
    guard path.hasPrefix("/") else {
      throw .choice(.plan(.executableNotAbsolute(row.executable)))
    }
  }

  /// The bytes at the row's executable, against the bytes the snapshot admitted
  /// — before a workspace is provisioned, a file is written or a child exists.
  ///
  /// A row with no baseline is left exactly as it was: its path held nothing
  /// when the configuration loaded, and what happens now is the spawner's own
  /// answer rather than an identity cowork never took.
  func demandTheAdmittedImage(_ row: any CLIDescribing) throws(LaunchRefusal) {
    guard let admitted = row.executableDigest else { return }
    let path = ExecutableImage.expandingHome(row.executable)
    guard ExecutableImage.digest(of: path) == admitted else {
      throw .executableReplaced(path)
    }
  }

  /// What this row is actually handed, as distinct from what the caller asked
  /// for.
  ///
  /// The carrier's directory is cowork's own, decided once here and carried on
  /// the request, so every later turn of a session resolves the same path. And
  /// a row that cannot carry standing text still has to hear cowork's denial
  /// rule, so it goes in front of the task instead — the record keeps the
  /// caller's brief as the caller wrote it, and this is the copy the worker
  /// gets. An empty task stays empty, and is refused as it always was.
  func addressed(
    _ request: LaunchRequest,
    to row: any CLIDescribing,
    talksBack: Bool,
  ) -> LaunchRequest {
    let carrier = files.standingDirectory(for: request.id)
    let rule = StandingRule.of(row)
    return request.updating {
      $0.invocation = $0.invocation.updating {
        $0.standingDirectory = carrier
        if rule == .task, !$0.task.isEmpty {
          $0.task = DenialRule.ahead(of: $0.task, talksBack: talksBack)
        }
      }
    }
  }

  func tokens(_ request: LaunchRequest) -> TokenValues {
    var values = TokenValues()
    values[.model] = request.invocation.model
    values[.effort] = request.invocation.effort
    values[.workspace] = request.invocation.workspace
    values[.resume] = request.invocation.resume
    return values
  }

  func materialize(
    _ invocation: Invocation,
    _ environment: WorkerEnvironment,
    row: any CLIDescribing,
    servers: ToolServerHandover,
    request: LaunchRequest,
  ) async throws(LaunchRefusal) -> LaunchPlan {
    let extraArguments = try await serverArguments(servers, request)
    guard request.inheritedIsolatedHome == nil || row.isolation != nil else {
      throw .choice(.isolation(.configurationRemoved))
    }
    var variables = environment.variables.merging(childEnvironment(request.id)) { _, new in new }
    if let isolation = row.isolation {
      try await variables.merge(isolate(isolation, request: request)) { _, new in new }
    }
    let journal = try await prepareJournal(row, request: request)
    let spec = try ProcessSpec(
      executable: invocation.executable,
      arguments: invocation.arguments + extraArguments + invocation.continuationArguments,
      environment: Self.environment(variables, journal: journal.environment, servers: servers),
      workingDirectory: invocation.workingDirectory,
      stdin: LaunchInput.shape(
        request,
        row: row,
      ),
      keepInputOpen: request.conversation != nil && row.session?.driver != "resume-per-turn",
    )
    let talksBack = servers.talksBack
    let carrierNotes = try await standingNotes(invocation, request: request, talksBack: talksBack)
    var plan = LaunchPlan(
      journal: journal.reader,
      spec: spec,
      resolvedSecrets: environment.resolvedSecrets.union(journal.secrets),
      carrierNotes: carrierNotes,
      extraArguments: extraArguments,
      invocation: request.invocationForLaunch,
    )
    plan.toolServers = servers.servers
    return plan
  }

  /// The dispatch's isolated home, fresh or inherited, and every variable the
  /// row's isolation sets from it.
  func isolate(
    _ isolation: any IsolationDescribing,
    request: LaunchRequest,
  ) async throws(LaunchRefusal) -> [String: String] {
    guard IsolatedVariables.areSettable(isolation) else {
      throw .choice(.isolation(.invalidVariable))
    }
    do {
      let path = if let home = request.inheritedIsolatedHome {
        try await homes.inherit(home, for: request.id)
      } else {
        try await homes.prepare(isolation, for: request.id)
      }
      guard let home = await homes.lease(for: request.id) else {
        throw LaunchRefusal.choice(.isolation(.identityUnavailable))
      }
      try await records.recordIsolatedHome(home, for: request.id)
      return try IsolatedVariables.variables(isolation, home: path)
    } catch let refusal as LaunchRefusal { throw refusal } catch {
      throw .choice(.isolation(.prepareFailed("\(error)")))
    }
  }

  // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#launch
  /// The worker's variables, then the journal's, then the servers' variable
  /// last, so nothing the row or the journal sets can replace it.
  static func environment(
    _ variables: [String: String],
    journal: [String: String],
    servers: ToolServerHandover,
  ) -> [String: String] {
    variables
      .merging(journal) { _, new in new }
      .merging(servers.environment) { _, new in new }
  }

  // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#launch

  /// The carrier holds cowork's rule and then the caller's prose. It is written
  /// for every dispatch on a row that can carry one, prose or no prose: the
  /// rule is cowork's to state, not the caller's to supply.
  private func standingNotes(
    _ invocation: Invocation,
    request: LaunchRequest,
    talksBack: Bool,
  ) async throws(LaunchRefusal) -> [String] {
    var carrierNotes: [String] = []
    if let standing = invocation.standingFile {
      do { try await files.write(
        DenialRule.ahead(of: request.standingText, talksBack: talksBack),
        to: standing,
        for: request.id,
        role: .standing,
      ) } catch { throw .unwritable(
        path: standing,
        reason: "\(error)",
      ) }
      carrierNotes = ["standing carrier created"]
    }
    return carrierNotes
  }

  /// Routing is supplied by the binary daemon. Standalone engine callers keep
  /// their existing closed environment and do not pretend a child server exists.
  func childEnvironment(_ id: DispatchID) -> [String: String] {
    guard !workerRouting.isEmpty else { return [:] }
    // The same key the survivor survey reads back out of the kernel, so the
    // mark a worker is launched with and the mark the search looks for cannot
    // drift apart.
    return workerRouting.merging([SystemProcessDiscovery.markVariable: id.value]) { _, new in new }
  }

  /// The servers file a file row needs in its workspace, or the flags a flag
  /// row needs with {mcp_config} filled by a file written beside the record.
  func serverArguments(
    _ servers: ToolServerHandover, _ request: LaunchRequest,
  ) async throws(LaunchRefusal) -> [String] {
    if let file = servers.file, let workspace = request.invocation.workspace {
      try await write(
        file.contents,
        to: URL(filePath: workspace).appending(path: file.relativePath).path,
        for: request.id,
      )
      return []
    }
    guard !servers.arguments.isEmpty else { return [] }
    // Resolver output is data. Only the file path is still a template token;
    // rescanning with dispatch values could change an immutable server command.
    var perLaunch = TokenValues()
    let configPath = files.toolServerConfigPath(for: request.id)
    if servers.arguments.contains(where: { $0.contains(Token.mcpConfig.rawValue) }) {
      try await write(
        ToolServerDocument.render(
          servers.servers,
          as: .mcpServersJSON,
        ),
        to: configPath,
        for: request.id,
      )
    }
    perLaunch[.mcpConfig] = configPath
    return Substitution().fill(
      servers.arguments,
      with: perLaunch,
    )
  }

  func write(
    _ contents: String,
    to path: String,
    for id: DispatchID,
  ) async throws(LaunchRefusal) {
    do { try await files.write(
      contents,
      to: path,
      for: id,
    ) } catch { throw .unwritable(
      path: path,
      reason: "\(error)",
    ) }
  }
}
