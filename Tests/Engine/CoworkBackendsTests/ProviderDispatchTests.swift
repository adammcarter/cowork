//: @use-case:backends.parity.provider_dispatch
import CoworkBackends
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.provider_dispatch")
struct ProviderDispatchTests {
  @Test func `sends and redacts`() async throws {
    let http = FakeCatalogueHTTP { _ in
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
    let output = try await relay.perform(
      provider,
      model: "model",
      task: "question",
      standing: "rules",
    )
    #expect(!String(decoding: output, as: UTF8.self).contains("secret-value"))
    #expect(String(decoding: output, as: UTF8.self).contains("answer"))
    let requests = await http.requests
    let request = try #require(requests.first)
    #expect(requests.count == 1)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/custom")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-value")
    let body = try #require(request.httpBody)
    #expect(String(decoding: body, as: UTF8.self).contains("rules"))
  }

  @Test(arguments: [401, 500, 200]) func `refuses invalid replies`(_ status: Int) async {
    let relay = providerRelay(
      http: FakeCatalogueHTTP { _ in
        CatalogueHTTPReply(status: status, body: Data("invalid".utf8))
      },
      credentials: EnvironmentCredentials([:]),
    )
    await #expect(throws: (any Error).self) {
      try await relay.perform(
        Provider(kind: .openAICompatible, baseURL: "https://example.invalid"),
        model: "m",
        task: "q",
        standing: nil,
      )
    }
  }

  @Test func `durable provider launch`() async throws {
    let records = MemoryRecordStore()
    let output = MemoryOutputStore(records: records)
    let http = FakeCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(#"{"choices":[{"message":{"content":"completed"}}]}"#.utf8),
    ) }
    let config = BackendFixtures.provider()
    let cli = ControlledLaunchers(records: records)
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
      ),
      as: "p",
    )
    #expect(try await handle.settled().state == .succeeded)
    let record = try #require(await records.read(id))
    #expect(record.completion != nil)
    #expect(record.pid == nil)
    #expect(record.backend == "p/model")
    #expect(await output.read(.stdout, of: id).sealed)
    #expect(await cli.requests.isEmpty)
  }

  @Test func `oversized and cancelled`() async {
    let provider = Provider(kind: .openAICompatible, baseURL: "https://example.invalid")
    let oversized = providerRelay(
      http: FakeCatalogueHTTP { _ in CatalogueHTTPReply(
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
      http: FakeCatalogueHTTP { _ in try await Task.sleep(for: .seconds(100))
        return CatalogueHTTPReply(status: 200, body: Data())
      },
      credentials: EnvironmentCredentials([:]),
    )
    let task = Task { try await relay.perform(provider, model: "m", task: "q", standing: nil) }
    task.cancel()
    await #expect(throws: (any Error).self) { try await task.value }
  }

  @Test(.soak) func `concurrent relays`() async throws {
    let http = FakeCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(#"{"choices":[{"message":{"content":"ok"}}]}"#.utf8),
    ) }
    let relay = providerRelay(http: http, credentials: EnvironmentCredentials([:]))
    try await withThrowingTaskGroup(of: Data.self) { group in
      for _ in 0 ..< 32 {
        group.addTask { try await relay.perform(
          Provider(kind: .openAICompatible, baseURL: "https://example.invalid"),
          model: "m",
          task: "q",
          standing: nil,
        ) }
      }
      for try await output in group {
        #expect(output == Data("ok".utf8))
      }
    }
    #expect(await http.requests.count == 32)
  }
}

//: @use-case:end backends.parity.provider_dispatch
