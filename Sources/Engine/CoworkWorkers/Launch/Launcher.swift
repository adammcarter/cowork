import CoworkConfig
import CoworkRecords
import Foundation

/// The one launcher.
///
/// Order is the rule: the record first, so a refusal has somewhere to land;
/// then the files the row needs; then the process. The ending is written before
/// the output is sealed, so a reader who sees a sealed output can trust the
/// record beside it. Every settlement goes through one gate, so a second exit,
/// cancel or timeout after the first is ignored.
public struct Launcher: Launching {
  private let configuration: any ConfigurationDescribing
  private let records: any RecordStoring
  private let output: any OutputStoring
  private let spawner: any ProcessSpawning
  private let identifying: any ProcessIdentifying
  private let credentials: any Credentials
  private let workerRouting: [String: String]
  private let coworkExecutable: String
  private let files: any LaunchFileWriting
  private let workspaces: (any WorkspaceProvisioning)?
  private let fingerprints: any BackendFingerprinting
  private let clock: any Clock<Duration>
  /// Told when a launch settles, so anything holding waiters on it is fed by
  /// this path rather than keeping an account of endings of its own.
  private let watching: (any SettlementWatching)?

  public init(
    configuration: any ConfigurationDescribing,
    records: any RecordStoring,
    output: any OutputStoring,
    spawner: any ProcessSpawning,
    credentials: any Credentials,
    coworkExecutable: String,
    workerRouting: [String: String] = [:],
    files: (any LaunchFileWriting)? = nil,
    clock: any Clock<Duration> = ContinuousClock(),
    watching: (any SettlementWatching)? = nil,
    identifying: any ProcessIdentifying = SystemProcessIdentity(),
    workspaces: (any WorkspaceProvisioning)? = nil,
    fingerprints: any BackendFingerprinting = backendFingerprinter(),
  ) {
    self.workspaces = workspaces ?? records.workspaceRoot.map { workspaceProvisioner(root: $0) }
    self.fingerprints = fingerprints
    self.configuration = configuration
    self.records = records
    self.output = output
    self.spawner = spawner
    self.identifying = identifying
    self.credentials = credentials
    self.workerRouting = workerRouting
    self.coworkExecutable = coworkExecutable
    self.files = files ?? LaunchFileWriter(records: records)
    self.clock = clock
    self.watching = watching
  }

  public func launch(
    _ request: LaunchRequest,
    as rowID: String,
  ) async throws(LaunchRefusal) -> any LaunchHandle {
    guard let row = configuration.clis[rowID] else { throw .noSuchRow(rowID) }
    try preflight(row, request)
    try request.validateChoices(in: configuration, row: rowID)
    let request = try await provision(request)
    try await createRecord(request, backend: rowID)
    let settler = settlement(for: request.id)
    let refusal: LaunchRefusal
    var outputFault: OutputStoreFailure?
    var processLaunched = false
    var carrierNotes: [String] = []
    do {
      do { try await output.create(request.id) } catch {
        outputFault = error
        throw error
      }
      let plan = try await plan(row, request)
      carrierNotes = plan.carrierNotes
      let deadline = row.timeoutSeconds.map { Date().addingTimeInterval(Double($0)) }
      let handle: any ProcessHandle
      do {
        handle = try await spawner.spawn(plan.spec)
        processLaunched = true
      } catch {
        throw LaunchRefusal.spawn(error)
      }
      try await recordProcess(handle, deadline: deadline, for: request.id)
      return await follow(
        handle,
        plan: plan,
        row: row,
        request: request,
        settler: settler,
      )
    } catch let known as LaunchRefusal {
      refusal = known
    } catch {
      refusal = .unwritable(
        path: "launch \(request.id)",
        reason: "\(error)",
      )
    }
    // A refusal after the record exists ends it as failed, so nothing is left
    // running on paper. The refusal itself is what the caller gets.
    await refuse(
      refusal,
      settler: settler,
      outputFault: outputFault,
      processLaunched: processLaunched,
      carrierNotes: carrierNotes,
    )
    throw refusal
  }
}

private extension Launcher {
  func settlement(for id: DispatchID) -> Settler {
    Settler(
      id: id,
      records: records,
      output: output,
      files: files,
      watching: watching,
      workspaceCleanup: workspaces.map { WorkspaceCleanup(
        records: records,
        workspaces: $0,
        spawner: spawner,
      ) },
    )
  }

  func refuse(
    _ refusal: LaunchRefusal,
    settler: Settler,
    outputFault: OutputStoreFailure?,
    processLaunched: Bool,
    carrierNotes: [String],
  ) async {
    await settler.settle(
      Ending(state: .failed, at: Date(), reason: "\(refusal)"),
      outputFault: outputFault,
      processObserved: processLaunched,
      notes: carrierNotes + (processLaunched ? [] : ["no process was launched"]),
    )
  }

  private func preflight(_ row: any CLIDescribing, _ request: LaunchRequest) throws(LaunchRefusal) {
    do {
      try InvocationBuilder.validateStanding(
        row,
        requested: request.standingText != nil || request.invocation.hasStandingText,
      )
    } catch { throw .invocation(error) }
    if row.verdict == .stopReason {
      throw .invalidChoice("unsupported verdict rule: stop_reason")
    }
    if request.invocation.hasStandingText, request.standingText == nil {
      throw .invalidChoice("standing text is missing")
    }
  }

  private func follow(
    _ handle: any ProcessHandle,
    plan: LaunchPlan,
    row: any CLIDescribing,
    request: LaunchRequest,
    settler: Settler,
  ) async -> any LaunchHandle {
    let run = Run(
      id: request.id,
      handle: handle,
      settler: settler,
      output: output,
      records: records,
      capture: WorkerCapture(
        mode: row.output,
        verdict: row.verdict,
        field: row.continuationField,
        secrets: plan.resolvedSecrets,
      ),
      notes: plan.carrierNotes,
    )
    await run.follow(
      timeout: row.timeoutSeconds.map { .seconds($0) },
      clock: clock,
    )
    return run
  }

  private func recordProcess(
    _ handle: any ProcessHandle, deadline: Date?, for id: DispatchID,
  ) async throws {
    do {
      let start = await identifying.startTime(of: handle.pid)
      try await records.recordProcess(
        handle.pid,
        startedAt: start,
        launchDeadline: deadline,
        for: id,
      )
    } catch {
      await handle.stop(gracePeriod: .zero)
      throw error
    }
  }

  private func record(
    _ request: LaunchRequest,
    backend: String,
  ) throws -> Record {
    var record = Record(
      id: request.id,
      backend: backend,
      intent: request.intent,
      origin: request.origin,
      startedAt: Date(),
      task: request.invocation.task,
      launchFiles: [],
    )
    record.predecessorInheritanceProven = request.predecessorInheritanceProven
    record.tags = request.tags ?? []
    record.launchFacts = try LaunchFacts(
      model: request.invocation.model,
      effort: request.invocation.effort,
      workspace: request.invocation.workspace,
      toolServers: request.toolServers.map { StoredToolServer(
        name: $0.name,
        environment: $0.environment,
      ) },
      standingPresent: request.standingText != nil || request.inheritedStandingPresence == true,
      backendFingerprint: fingerprints.fingerprint(
        backend,
        in: configuration,
      ),
      workers: request.attachment(
        in: configuration,
        row: backend,
      ).rawValue,
      provider: request.provider,
      provisionedWorkspace: request.inheritedWorkspace,
      teardown: request.teardown,
    )
    if request.conversation == .streamJSON {
      var journal = ConversationJournal()
      journal.turn = 1
      journal.phase = .running
      record.conversation = journal
    }
    return record
  }

  /// The pure pieces, in order, and the files they call for. Throws the piece's
  /// own refusal, wrapped.
  private func plan(
    _ row: any CLIDescribing,
    _ request: LaunchRequest,
  ) async throws(LaunchRefusal) -> LaunchPlan {
    var values = TokenValues()
    values[.model] = request.invocation.model
    values[.effort] = request.invocation.effort
    values[.workspace] = request.invocation.workspace
    values[.resume] = request.invocation.resume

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
        workspaceProvisioned: request.workspaceProvisioned,
      )
    } catch { throw .toolServers(error) }
    let invocation: Invocation
    let asked = InvocationRequest(
      task: request.invocation.task,
      model: request.invocation.model,
      effort: request.invocation.effort,
      workspace: request.invocation.workspace,
      resume: request.invocation.resume,
      hasStandingText: request.standingText != nil,
      fallbackWorkingDirectory: request.invocation.fallbackWorkingDirectory,
    )
    do { invocation = try InvocationBuilder().build(
      row,
      for: asked,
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
      arguments: invocation.arguments + serverArguments(servers, request),
      request: request,
    )
  }

  private func materialize(
    _ invocation: Invocation,
    _ environment: WorkerEnvironment,
    row: any CLIDescribing,
    arguments: [String],
    request: LaunchRequest,
  ) async throws(LaunchRefusal) -> LaunchPlan {
    let spec = try ProcessSpec(
      executable: invocation.executable,
      arguments: arguments,
      environment: environment.variables.merging(childEnvironment(request.id)) { _, new in new },
      workingDirectory: invocation.workingDirectory,
      stdin: LaunchInput.shape(
        request,
        row: row,
      ),
      keepInputOpen: request.conversation == .streamJSON,
    )
    var carrierNotes: [String] = []
    if let standing = invocation.standingFile, let text = request.standingText {
      try await write(
        text,
        to: standing,
        for: request.id,
      )
      carrierNotes = ["standing carrier created"]
    }
    return LaunchPlan(
      spec: spec,
      resolvedSecrets: environment.resolvedSecrets,
      carrierNotes: carrierNotes,
    )
  }

  /// Routing is supplied by the binary daemon. Standalone engine callers keep
  /// their existing closed environment and do not pretend a child server exists.
  private func childEnvironment(_ id: DispatchID) -> [String: String] {
    guard !workerRouting.isEmpty else { return [:] }
    return workerRouting.merging(["COWORK_DISPATCH_ID": id.value]) { _, new in new }
  }

  /// The servers file a file row needs in its workspace, or the flags a flag
  /// row needs with {mcp_config} filled by a file written beside the record.
  private func serverArguments(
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

  private func write(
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

private extension Launcher {
  func createRecord(
    _ request: LaunchRequest,
    backend: String,
  ) async throws(LaunchRefusal) {
    do {
      try await records.create(record(
        request,
        backend: backend,
      ))
    } catch {
      if request.provisionWorkspace == true, let workspace = request.inheritedWorkspace {
        do { try await workspaces?.reclaim(workspace) } catch {
          throw .unwritable(
            path: workspace.path,
            reason: "workspace rollback: \(error)",
          )
        }
      }
      throw .unwritable(
        path: "record \(request.id)",
        reason: "\(error)",
      )
    }
  }

  func provision(_ request: LaunchRequest) async throws(LaunchRefusal) -> LaunchRequest {
    guard request.provisionWorkspace == true else { return request }
    guard let workspaces else { throw .invalidChoice("workspace provisioning is unavailable") }
    do { return try await request.placed(in: workspaces.provision(for: request.id)) } catch {
      throw .unwritable(
        path: "provisioned workspace",
        reason: "\(error)",
      )
    }
  }
}
