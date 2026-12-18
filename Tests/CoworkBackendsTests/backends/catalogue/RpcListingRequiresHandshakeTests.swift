import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkToolKit
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.catalogue.rpc-listing-requires-handshake")
struct RpcListingRequiresHandshakeTests {
  // @use-case:backends.catalogue.rpc-listing-requires-handshake#unit-tests.metadata
  @Test func metadata() async throws {
    let runner = MockBackendProgram { _ in
      BackendFixtures
        .reply(#"{"id":1,"result":{"data":[{"id":"p/東京","isDefault":true,"supportedReason"# +
          #"ingEfforts":[{"reasoningEffort":"high"}],"defaultReasoningEffort":"high""# +
          #"}]}}"#)
    }
    let rows = try await BackendFixtures.service(programs: runner).models(
      BackendFixtures.config(cli: BackendFixtures.cli(source: .stdioJSONRPCModelList)),
      backend: "c",
    )
    #expect(rows.first?.defaultModel == "p/東京")
    #expect(rows.first?.models.first?.efforts == ["high"])
    #expect(rows.first?.models.first?.defaultEffort == "high")
  }

  // @use-case:end backends.catalogue.rpc-listing-requires-handshake#unit-tests.metadata

  // @use-case:backends.catalogue.rpc-listing-requires-handshake#unit-tests.real-handshake
  @Test func `real handshake`() async throws {
    let script = (#"read init; case "$init" in *initialize*) ;; *) exit 9;; esac; printf '{""# +
      #"id":0,"result":{}}\n'; read list; case "$list" in *model/list*) ;; *) ex"# +
      #"it 8;; esac; printf '{"method":"notice"}\n{"id":1,"result":{"data":[{"id"# +
      #"":"a/b"}]}}\n'; sleep 30"#)
    let runner = backendProgramRunner()
    let result = try await runner.run(
      ProcessSpec(
        executable: "/bin/sh",
        arguments: [
          "-c",
          script,
        ],
        environment: [:],
        keepInputOpen: true,
      ),
      mode: .rpc,
      within: .seconds(30),
      bytes: 4096,
    )
    #expect(String(decoding: result.output, as: UTF8.self).contains("a/b"))
  }

  // @use-case:end backends.catalogue.rpc-listing-requires-handshake#unit-tests.real-handshake

  // @use-case:backends.catalogue.rpc-listing-requires-handshake#unit-tests.handshake-refused
  @Test func `handshake refused`() async throws {
    let script = #"read init; "# +
      #"printf '{"id":0,"error":{"message":"secret"}}\n'; read forbidden; exit 99"#
    await #expect(throws: BackendFailure.noAnswer) {
      try await backendProgramRunner().run(
        ProcessSpec(
          executable: "/bin/sh",
          arguments: [
            "-c",
            script,
          ],
          environment: [:],
          keepInputOpen: true,
        ),
        mode: .rpc,
        within: .seconds(30),
        bytes: 4096,
      )
    }
  }

  // @use-case:end backends.catalogue.rpc-listing-requires-handshake#unit-tests.handshake-refused

  // @use-case:backends.catalogue.rpc-listing-requires-handshake#unit-tests.fragmented-conversation
  @Test func `fragmented conversation`() async throws {
    let spawner = MockCatalogueSpawner()
    let result = try await backendProgramRunner(spawner: spawner).run(
      ProcessSpec(executable: "/fake", arguments: [], environment: [:]),
      mode: .rpc,
      within: .seconds(1),
      bytes: 4096,
    )
    #expect(String(decoding: result.output, as: UTF8.self).contains("fragmented"))
    let initial = try #require(await spawner.specs.first?.stdin)
    #expect(try JSONDecoder().decode(JSON.self, from: initial)["method"].string == "initialize")
    let inputs = await spawner.process.inputs
    #expect(inputs.count == 1)
    let request = try JSONDecoder().decode(JSON.self, from: #require(inputs.first))
    #expect(request["method"].string == "model/list")
    #expect(request["jsonrpc"].string == "2.0")
    #expect(await spawner.process.stopped)
  }

  // @use-case:end backends.catalogue.rpc-listing-requires-handshake#unit-tests.fragmented-conversation

  // @use-case:backends.catalogue.rpc-listing-requires-handshake#unit-tests.independent-conversations
  @Test(.soak) func `independent conversations`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 100 {
        group.addTask { try await `fragmented conversation`() }
      }
      try await group.waitForAll()
    }
  }
  // @use-case:end backends.catalogue.rpc-listing-requires-handshake#unit-tests.independent-conversations
}
