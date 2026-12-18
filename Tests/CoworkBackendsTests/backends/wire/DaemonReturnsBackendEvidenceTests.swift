import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.wire.daemon-returns-backend-evidence", .timeLimit(.minutes(1)))
struct DaemonReturnsBackendEvidenceTests {
  // @use-case:backends.wire.daemon-returns-backend-evidence#unit-tests.catalogue-tool
  @Test func `catalogue tool`() async throws {
    let longID = String(repeating: "東京/", count: 100)
    let http = MockCatalogueHTTP { _ in try CatalogueHTTPReply(
      status: 200,
      body: JSONSerialization.data(withJSONObject: ["data": [["id": longID]]]),
    ) }
    let rows = try await BackendFixtures.service(http: http).models(
      BackendFixtures.provider(),
      backend: "p",
    )
    let result = RegistryResult.backendCatalogues(rows)
    let decoded = try JSONDecoder().decode(RegistryResult.self, from: JSONEncoder().encode(result))
    let daemon = MemoryToolDaemon()
    await daemon.setResult(decoded)
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "backend_models" })
    let answer = await tool.call(arguments: ["backend": "p"])
    #expect(answer.value["isError"] == false)
    let payload = try #require(answer.value["structuredContent"]["catalogue"].string)
    let returned = try JSONDecoder().decode([BackendCatalogue].self, from: Data(payload.utf8))
    #expect(returned.first?.models.first?.id == longID)
  }

  // @use-case:end backends.wire.daemon-returns-backend-evidence#unit-tests.catalogue-tool

  // @use-case:backends.wire.daemon-returns-backend-evidence#unit-tests.proof-tool
  @Test func `proof tool`() async throws {
    let proof = try await BackendFixtures.service().prove(BackendFixtures.config(), backend: "c")
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.backendProof(proof))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "backend_prove" })
    let result = await tool.call(arguments: ["backend": "c"])
    #expect(result.value["isError"] == false)
    #expect(result.value["structuredContent"]["hands"].string == "not_proven")
  }

  // @use-case:end backends.wire.daemon-returns-backend-evidence#unit-tests.proof-tool

  // @use-case:backends.wire.daemon-returns-backend-evidence#unit-tests.real-socket
  @Test func `real socket`() async throws {
    let files = MockProofFiles()
    let programs = MockBackendProgram { spec in
      if let task = spec.arguments.last {
        await files.write(task: task)
      }
      return BackendFixtures.reply("daemon-model\n")
    }
    let stage = try DaemonStage(afterwards: .loads(BackendFixtures.config()))
    let rig = DaemonRig(
      stage: stage,
      backends: BackendFixtures.service(programs: programs, files: files),
    )
    let (running, _) = rig.start()
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    await rig.acceptor.hand(SocketSession(
      over: DescriptorChannel(descriptor: pair.mine),
      clock: ManualClock(),
    ))
    _ = try await client.attach(stage.hello())
    let models = try await client.call(.backendModels(request: "models", backend: "c"))
    if case let .backendCatalogues(rows) = models {
      #expect(rows.first?.transcript == ["daemon-model"])
    } else {
      Issue.record("daemon catalogue missing")
    }
    let proof = try await client.call(.backendProve(request: "proof", backend: "c"))
    if case let .backendProof(value) = proof {
      #expect(value.proven)
    } else {
      Issue.record("daemon proof missing")
    }
    let missing = try await client.call(.backendModels(request: "bad", backend: "missing"))
    if case let .failed(said) = missing {
      #expect(said.word == .refused("backend.unknown"))
    } else {
      Issue.record("missing correlated refusal")
    }
    let unlisted = try await client.call(.backends(request: "list", backend: "missing"))
    if case let .failed(said) = unlisted {
      #expect(said.word == .refused("backend.unknown"))
    } else {
      Issue.record("missing listing refusal")
    }
    await client.close()
    pair.theyHangUp()
    await rig.stop(running)
  }

  // @use-case:end backends.wire.daemon-returns-backend-evidence#unit-tests.real-socket

  // @use-case:backends.wire.daemon-returns-backend-evidence#unit-tests.concurrent-tools
  @Test(.soak) func `concurrent tools`() async throws {
    let daemon = MemoryToolDaemon()
    let rows = try await BackendFixtures.service().models(BackendFixtures.config(), backend: "c")
    await daemon.setResult(.backendCatalogues(rows))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "backend_models" })
    await withTaskGroup(of: Bool.self) { group in
      for _ in 0 ..<
        100
      {
        group.addTask { await tool.call(arguments: ["backend": "c"]).value["isError"] == false }
      }
      for await success in group {
        #expect(success)
      }
    }
    #expect(await daemon.recordedAsks.count == 100)
  }
  // @use-case:end backends.wire.daemon-returns-backend-evidence#unit-tests.concurrent-tools
}
