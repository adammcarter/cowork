import CoworkConfig
import CoworkFailures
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
  let configuration: any ConfigurationDescribing
  let records: any RecordStoring
  let output: any OutputStoring
  let spawner: any ProcessSpawning
  let identifying: any ProcessIdentifying
  let credentials: any Credentials
  let workerRouting: [String: String]
  let coworkExecutable: String
  let files: any LaunchFileWriting
  let workspaces: (any WorkspaceProvisioning)?
  let homes: any IsolatedHomeProviding
  let fingerprints: any BackendFingerprinting
  let clock: any Clock<Duration>
  /// Told when a launch settles, so anything holding waiters on it is fed by
  /// this path rather than keeping an account of endings of its own.
  let watching: (any SettlementWatching)?
  /// Told when a dispatch's output is sealed, so the configured age rule runs
  /// where work happens rather than on a timer.
  let sealObserver: (any OutputSealObserving)?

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
    homes: (any IsolatedHomeProviding)? = nil,
    sealObserver: (any OutputSealObserving)? = nil,
  ) {
    self.sealObserver = sealObserver
    self.workspaces = workspaces ?? records.workspaceRoot.map { workspaceProvisioner(root: $0) }
    self
      .homes = homes ?? FileIsolatedHomes(root: records.workspaceRoot?.deletingLastPathComponent())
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
      let plan = try await preparePlan(row, request, rowID: rowID, settler: settler)
      carrierNotes = plan.carrierNotes
      let deadline = Self.deadline(row, request)
      try await authorise(request.id)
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
  func preparePlan(
    _ row: any CLIDescribing,
    _ request: LaunchRequest,
    rowID: String,
    settler: Settler,
  ) async throws -> LaunchPlan {
    let plan = try await detachedPlan(row, request, rowID: rowID)
    await configureCleanup(settler, secrets: plan.resolvedSecrets)
    return plan
  }

  func configureCleanup(_ settler: Settler, secrets: Set<String>) async {
    await settler.redactAtSeal(secrets)
    if let workspaces {
      await settler.cleanup(using: WorkspaceCleanup(
        records: records,
        workspaces: workspaces,
        spawner: spawner,
        secrets: secrets,
      ))
    }
  }

  func settlement(for id: DispatchID) -> Settler {
    Settler(
      id: id,
      records: records,
      output: output,
      files: files,
      watching: watching,
      homes: homes,
      workspaceCleanup: workspaces.map { WorkspaceCleanup(
        records: records,
        workspaces: $0,
        spawner: spawner,
      ) },
      sealObserver: sealObserver,
    )
  }

  func refuse(
    _ refusal: LaunchRefusal,
    settler: Settler,
    outputFault: OutputStoreFailure?,
    processLaunched: Bool,
    carrierNotes: [String],
  ) async {
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#refused-launch-stored
    // The ending holds the refusal's word; its text is kept beside it, for the
    // command line, and never sent.
    let ending = Ending(
      state: .failed,
      at: Date(),
      reason: refusal.word.text,
      detail: refusal.settlementReason,
    )
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#refused-launch-stored
    await settler.settle(
      ending,
      outputFault: outputFault,
      processObserved: processLaunched,
      notes: carrierNotes + (processLaunched ? [] : ["no process was launched"]),
    )
  }

  private func preflight(_ row: any CLIDescribing, _ request: LaunchRequest) throws(LaunchRefusal) {
    if request.conversation != nil {
      try SessionSelection.validate(row)
      if row.session?.protocolName == .acp || row.session?.driver == "acp" {
        guard request.invocation.resume == nil, request.toolServers.isEmpty else {
          throw .invalidChoice("interactive.acp_resume_or_tool_servers_unsupported")
        }
      }
    }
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
    let capture = WorkerCapture(
      mode: row.output,
      verdict: row.verdict,
      field: row.continuationField,
      secrets: plan.resolvedSecrets,
      sessionProtocol: request.conversation != nil ? row.session?.protocolName : nil,
      requiresDeclaration: request.conversation != nil
        &&
        (plan.journal != nil || row.session?.protocolName == .acp || row.session?
          .driver == "acp"),
    )
    // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#kernel-streams-judged-at-settlement
    // A kernel-written stream never reaches the run's capture, so judging it
    // there would judge silence. The settler reads it back instead.
    let kernelWritten = plan.spec.kernelStreams != nil
    if kernelWritten {
      await settler.judgeKeptStream(using: KeptStreamJudge(capture: capture))
    }
    // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#kernel-streams-judged-at-settlement
    let run = Run(
      id: request.id,
      handle: handle,
      settler: settler,
      output: output,
      records: records,
      capture: kernelWritten ? WorkerCapture(secrets: plan.resolvedSecrets) : capture,
      notes: plan.carrierNotes,
      driver: sessionDriver(row, request: request, plan: plan),
      session: request.conversation != nil ? row.session : nil,
      attachment: request.attachment(in: configuration, cli: row),
    )
    await run.follow(
      timeout: request.conversation == nil ? row.timeoutSeconds.map { .seconds($0) } : nil,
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
}

private extension Launcher {
  /// The absolute bound this launch runs under, frozen before the spawn: a
  /// conversation is bounded by its session's total, anything else by the row.
  static func deadline(_ row: some CLIDescribing, _ request: LaunchRequest) -> Date? {
    let bound = request.conversation == nil ? row.timeoutSeconds : row.session?.totalSeconds
    return bound.map { Date().addingTimeInterval(Double($0)) }
  }

  /// Opens the launch window: from here until the spawn is registered nobody
  /// knows whether a worker exists, and the record says exactly that.
  func authorise(_ id: DispatchID) async throws(LaunchRefusal) {
    do { _ = try await records.authoriseLaunch(for: id) } catch {
      throw .unwritable(path: "record \(id)", reason: "\(error)")
    }
  }

  func createRecord(
    _ request: LaunchRequest,
    backend: String,
  ) async throws(LaunchRefusal) {
    do {
      try await records.create(request.admittedRecord(
        backend: backend,
        configuration: configuration,
        fingerprints: fingerprints,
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
