import CoworkBackends
import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

/// One scripted endpoint and the dispatch machinery around it: a fake HTTP
/// station, a memory record store and a provider launcher wired together, so a
/// suite states the reply and reads back what the record came to.
///
/// The station is a fake at the `CatalogueHTTP` seam rather than a socket: no
/// suite using this can reach a real provider, and the reply — including a
/// status with a transport fault under it — is stated rather than provoked.
public actor EndpointStage {
  /// What one dispatch left behind.
  public struct Settled: Sendable {
    public let record: Record?
    public let stdout: Data
    public let stderr: Data
  }

  public let id: DispatchID
  public let records: MemoryRecordStore
  public let output: MemoryOutputStore
  public let http: MockCatalogueHTTP
  /// Held closed by a suite that wants the answer kept back until it says so.
  public let holding: Suspension
  /// What a cancellation's grace runs on. No suite here turns it, so a held
  /// answer is always let through within the grace, however slow the machine.
  public let clock = ManualClock()
  private let kind: ProviderKind
  private let configuration: Configuration
  private let credentials: EnvironmentCredentials

  /// `status` of nil is the connection nobody answered: the station throws the
  /// transport's own "no answer" rather than returning a reply with a made-up
  /// status in it.
  public init(
    status: Int? = 200,
    body: String = "",
    fault: Int? = nil,
    kind: ProviderKind = .openAICompatible,
    held: Bool = false,
    secret: String? = nil,
    id: DispatchID = DaemonStage.id(9001),
  ) {
    let records = MemoryRecordStore()
    let holding = Suspension(open: !held)
    self.id = id
    self.records = records
    self.kind = kind
    self.holding = holding
    output = MemoryOutputStore(records: records)
    // A secret names a credential the row sends, so a suite can see what
    // the provider echoing it back comes to.
    configuration = BackendFixtures.provider(
      credential: secret.flatMap { _ in CredentialReference(reference: "env:STAGE_TOKEN") },
    )
    credentials = EnvironmentCredentials(secret.map { ["STAGE_TOKEN": $0] } ?? [:])
    http = MockCatalogueHTTP { _ in
      await holding.wait()
      // A receive that has been torn down produces nothing, exactly as the
      // real one does. Without this the station answers a cancelled task
      // happily, and a suite asking whether the evidence path was closed
      // cannot tell the two builds apart.
      try Task.checkCancellation()
      guard let status else { throw BackendFailure.noAnswer }
      return CatalogueHTTPReply(status: status, body: Data(body.utf8), fault: fault)
    }
  }

  /// What the relay made of the scripted reply, with nothing recorded.
  public func relayed(task: String = "q", standing: String? = nil) async throws -> EndpointOutcome {
    try await relay().perform(provider(), model: "m", task: task, standing: standing)
  }

  /// Start one dispatch through the provider launcher.
  public func launch(
    workspace: String? = nil,
    provisionWorkspace: Bool = false,
  ) async throws(LaunchRefusal) -> any LaunchHandle {
    try await launcher().launch(
      LaunchRequest(
        id: id,
        intent: "endpoint",
        origin: Origin(session: "s"),
        invocation: InvocationRequest(task: "q", model: "model", workspace: workspace),
        provisionWorkspace: provisionWorkspace ? true : nil,
      ),
      as: "p",
    )
  }

  /// Start one dispatch and read back everything it left behind.
  public func settle(
    workspace: String? = nil,
    provisionWorkspace: Bool = false,
  ) async throws -> Settled {
    let handle = try await launch(workspace: workspace, provisionWorkspace: provisionWorkspace)
    _ = try? await handle.settled()
    return await read()
  }

  /// Everything the record and both channels hold right now.
  public func read() async -> Settled {
    await Settled(
      record: records.read(id),
      stdout: output.read(.stdout, of: id).bytes,
      stderr: output.read(.stderr, of: id).bytes,
    )
  }

  /// Let a held-back answer through.
  public func letAnswerThrough() async {
    await holding.release()
  }

  /// Returns once an ending has been claimed and written for the dispatch.
  ///
  /// A suite that cancels and then lets a held answer through waits here in
  /// between: a cancel asked for is not yet a cancel that stands, and an
  /// answer let through before it stands is an answer on time, which wins.
  public func ended() async {
    while await records.read(id)?.ending == nil {
      await Task.yield()
    }
  }

  /// Whether the station has been reached at all yet.
  public func stationEntered() async -> Bool {
    await holding.entered
  }

  public func requestCount() async -> Int {
    await http.requests.count
  }

  private func provider() -> Provider {
    Provider(kind: kind, baseURL: "https://example.invalid")
  }

  private func relay() -> any ProviderRelaying {
    providerRelay(http: http, credentials: credentials)
  }

  private func launcher() -> any Launching {
    providerLauncher(
      configuration: configuration,
      relay: relay(),
      records: records,
      output: output,
      clock: clock,
    )
  }
}
