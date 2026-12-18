import CoworkBackends
import CoworkConfig
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.provider-dispatch", .timeLimit(.minutes(1)))
struct ProviderDispatchTests {
  // @use-case:backends.parity.provider-dispatch#unit-tests.sends-and-redacts
  @Test func `sends and redacts`() async throws {
    let http = MockCatalogueHTTP { _ in
      CatalogueHTTPReply(
        status: 200,
        body: Data(#"{"choices":[{"message":{"content":"answer secret-value"}}]}"#.utf8),
      )
    }
    let relay = providerRelay(
      http: http,
      credentials: EnvironmentCredentials(["SOURCE_TOKEN": "secret-value"]),
    )
    let provider = Provider(
      kind: .openAICompatible,
      baseURL: "https://example.invalid",
      chatPath: "/custom",
      credential: CredentialReference(reference: "env:SOURCE_TOKEN"),
    )
    let outcome = try await relay.perform(
      provider,
      model: "model",
      task: "question",
      standing: "rules",
    )
    let output = outcome.answer
    #expect(outcome.succeeded)
    #expect(!String(decoding: output, as: UTF8.self).contains("secret-value"))
    #expect(String(decoding: output, as: UTF8.self).contains("answer"))
    let requests = await http.requests
    let request = try #require(requests.first)
    #expect(requests.count == 1)
    #expect(request.httpMethod == "POST")
    #expect(request.timeoutInterval > 31_536_000)
    #expect(request.url?.path == "/custom")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-value")
    let body = try #require(request.httpBody)
    #expect(String(decoding: body, as: UTF8.self).contains("rules"))
  }

  // @use-case:end backends.parity.provider-dispatch#unit-tests.sends-and-redacts

  // @use-case:backends.parity.provider-dispatch#unit-tests.refuses-invalid-replies
  @Test(arguments: [401, 500, 200]) func `refuses invalid replies`(_ status: Int) async throws {
    let relay = providerRelay(
      http: MockCatalogueHTTP { _ in
        CatalogueHTTPReply(status: status, body: Data("invalid".utf8))
      },
      credentials: EnvironmentCredentials([:]),
    )
    let outcome = try await relay.perform(
      Provider(kind: .openAICompatible, baseURL: "https://example.invalid"),
      model: "m",
      task: "q",
      standing: nil,
    )
    #expect(!outcome.succeeded)
    #expect(outcome.reason != nil)
  }

  // @use-case:end backends.parity.provider-dispatch#unit-tests.refuses-invalid-replies

  // @use-case:backends.parity.provider-dispatch#unit-tests.durable-provider-launch
  @Test(arguments: [
    CoworkConfig.Attachment.attached,
    .detached,
  ]) func `durable provider launch`(_ attachment: CoworkConfig.Attachment) async throws {
    let records = MemoryRecordStore()
    let output = MemoryOutputStore(records: records)
    let http = MockCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(#"{"choices":[{"message":{"content":"completed"}}]}"#.utf8),
    ) }
    let config = BackendFixtures.provider()
    let cli = MockControlledLaunchers(records: records)
    let launcher = routedLauncher(
      configuration: config,
      cli: cli,
      provider: providerLauncher(
        configuration: config,
        relay: providerRelay(http: http, credentials: EnvironmentCredentials([:])),
        records: records,
        output: output,
      ),
    )
    let id = DaemonStage.id(501)
    let handle = try await launcher.launch(
      LaunchRequest(
        id: id,
        intent: "provider proof",
        origin: Origin(session: "s"),
        invocation: InvocationRequest(
          task: "question",
          model: "model",
        ),
        workers: attachment,
      ),
      as: "p",
    )
    #expect(try await handle.settled().state == .succeeded)
    let record = try #require(await records.read(id))
    #expect(record.completion != nil)
    #expect(record.pid == nil)
    #expect(record.backend == "p/model")
    #expect(record.task == "question")
    #expect(record.launchFacts?.model == "model")
    #expect(record.launchFacts?.provider == "p")
    #expect(record.launchFacts?.workers == attachment.rawValue)
    #expect(handle.attachment == attachment)
    #expect(await output.read(.stdout, of: id).sealed)
    #expect(await cli.requests.isEmpty)
  }

  // @use-case:end backends.parity.provider-dispatch#unit-tests.durable-provider-launch

  // @use-case:backends.parity.provider-dispatch#unit-tests.proof-deadline-does-not-terminate-task
  @Test func `proof deadline does not terminate task`() async throws {
    let clock = ManualClock()
    let asked = Tally()
    let answering = Suspension()
    let http = MockCatalogueHTTP { _ in
      asked.add("asked")
      await answering.wait()
      return CatalogueHTTPReply(
        status: 200,
        body: Data(#"{"choices":[{"message":{"content":"late answer"}}]}"#.utf8),
      )
    }
    let relay = providerRelay(
      http: http,
      credentials: EnvironmentCredentials([:]),
      clock: clock,
      bounds: BackendBounds(proofTime: .milliseconds(1)),
    )
    async let result = relay.perform(
      Provider(kind: .openAICompatible, baseURL: "https://example.invalid"),
      model: "m",
      task: "q",
      standing: nil,
    )
    await asked.reach("asked", 1)
    try #require(asked.count("asked") == 1)
    // The request is in flight and nothing times it: the dial goes a whole
    // proof bound past, and the answer that comes after still stands.
    #expect(clock.sleeping == 0)
    clock.advance(by: .seconds(60))
    await answering.release()
    #expect(try await result.answer == Data("late answer".utf8))
  }

  // @use-case:end backends.parity.provider-dispatch#unit-tests.proof-deadline-does-not-terminate-task

  // @use-case:backends.parity.provider-dispatch#unit-tests.observation-expiry-leaves-provider-running
  @Test func `observation expiry leaves provider running`() async throws {
    let records = MemoryRecordStore()
    let config = BackendFixtures.provider()
    let answering = Suspension()
    let http = MockCatalogueHTTP { _ in
      await answering.wait()
      return CatalogueHTTPReply(
        status: 200,
        body: Data(#"{"choices":[{"message":{"content":"late"}}]}"#.utf8),
      )
    }
    let launcher = providerLauncher(
      configuration: config,
      relay: providerRelay(
        http: http,
        credentials: EnvironmentCredentials([:]),
      ),
      records: records,
      output: MemoryOutputStore(records: records),
    )
    let id = DaemonStage.id(503)
    let handle = try await launcher.launch(LaunchRequest(
      id: id,
      intent: "wait",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "q", model: "m"),
    ), as: "p")
    let waits: any Waiting = Waits(records: records, clock: ManualClock(), rereading: ManualClock())
    #expect(await waits.wait(for: id, bound: .zero) == .boundElapsed(after: .zero, waitsRunOut: 1))
    #expect(await records.read(id)?.completion == nil)
    // Only now does the provider answer: the expired observation left it running.
    await answering.release()
    #expect(try await handle.settled().state == .succeeded)
  }

  // @use-case:end backends.parity.provider-dispatch#unit-tests.observation-expiry-leaves-provider-running

  // @use-case:backends.parity.provider-dispatch#unit-tests.oversized-and-cancelled
  @Test func `oversized and cancelled`() async {
    let provider = Provider(kind: .openAICompatible, baseURL: "https://example.invalid")
    let oversized = providerRelay(
      http: MockCatalogueHTTP { _ in CatalogueHTTPReply(
        status: 200,
        body: Data(repeating: 65, count: 300_000),
      ) },
      credentials: EnvironmentCredentials([:]),
    )
    await #expect(throws: BackendFailure.responseTooLarge) { try await oversized.perform(
      provider,
      model: "m",
      task: "q",
      standing: nil,
    ) }
    let relay = providerRelay(
      http: MockCatalogueHTTP { _ in
        await Tally.untilCancelled()
        throw CancellationError()
      },
      credentials: EnvironmentCredentials([:]),
    )
    let task = Task { try await relay.perform(provider, model: "m", task: "q", standing: nil) }
    task.cancel()
    await #expect(throws: (any Error).self) { try await task.value }
  }

  // @use-case:end backends.parity.provider-dispatch#unit-tests.oversized-and-cancelled

  // @use-case:backends.parity.provider-dispatch#unit-tests.concurrent-relays
  @Test(.soak) func `concurrent relays`() async throws {
    let http = MockCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(#"{"choices":[{"message":{"content":"ok"}}]}"#.utf8),
    ) }
    let relay = providerRelay(http: http, credentials: EnvironmentCredentials([:]))
    try await withThrowingTaskGroup(of: EndpointOutcome.self) { group in
      for _ in 0 ..< 32 {
        group.addTask { try await relay.perform(
          Provider(kind: .openAICompatible, baseURL: "https://example.invalid"),
          model: "m",
          task: "q",
          standing: nil,
        ) }
      }
      for try await outcome in group {
        #expect(outcome.answer == Data("ok".utf8))
      }
    }
    #expect(await http.requests.count == 32)
  }
  // @use-case:end backends.parity.provider-dispatch#unit-tests.concurrent-relays
}
