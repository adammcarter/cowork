import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("config.parity.project-selection", .timeLimit(.minutes(1)))
struct ProjectSelectionTests {
  // @use-case:config.parity.project-selection#unit-tests.selected-rows-and-models
  @Test func `selected rows and models`() throws {
    let config = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      clis: ["visible": BackendFixtures.cli(), "hidden": BackendFixtures.cli()],
      profiles: ["safe": Profile(cliModels: ["visible": ["allowed"]])],
    )
    let selected = try ProjectSelection().apply(["profiles": .array([.string("safe")])], to: config)
    #expect(Set(selected.clis.keys) == ["visible"])
    #expect(throws: (any Error).self) { try RouteResolver().resolve("hidden", in: selected) }
    #expect(throws: (any Error).self) { try RouteResolver().resolve("visible/denied", in: selected)
    }
    #expect(try RouteResolver().resolve("visible/allowed", in: selected).model == "allowed")
    let empty = try ProjectSelection().apply(["profiles": .array([])], to: config)
    #expect(empty.clis.isEmpty)
  }

  // @use-case:end config.parity.project-selection#unit-tests.selected-rows-and-models

  // @use-case:config.parity.project-selection#unit-tests.invalid-selection
  @Test(arguments: [
    "profiles = [\"missing\"]",
    "profiels = []",
    "profiles = [\"safe\", \"safe\"]",
    "profiles = 1",
  ])
  func `invalid selection`(_ text: String) throws {
    let config = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      profiles: ["safe": Profile()],
    )
    let document = try TOMLDocumentReader().read(text)
    #expect(throws: (any Error).self) { try ProjectSelection().apply(document, to: config) }
  }

  // @use-case:end config.parity.project-selection#unit-tests.invalid-selection

  // @use-case:config.parity.project-selection#unit-tests.running-daemon-masks-before-enumeration-and-admission
  @Test func `running daemon masks before enumeration and admission`() async throws {
    let config = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      clis: ["visible": BackendFixtures.cli(), "hidden": BackendFixtures.cli()],
      profiles: ["safe": Profile(clis: ["visible"])],
    )
    let stage = try DaemonStage(afterwards: .loads(config))
    let project = stage.root.url.appending(path: "cowork.toml")
    try "profiles = [\"safe\"]".write(to: project, atomically: true, encoding: .utf8)
    let running = stage.start()
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    await stage.acceptor.hand(SocketSession(
      over: DescriptorChannel(descriptor: pair.mine),
      clock: ManualClock(),
    ))
    _ = try await client.attach(stage.hello(at: stage.root.url.path))
    let result = try await client.call(.backends(request: "b", backend: nil))
    guard case let .backends(listing) = result else { Issue.record("No backends")
      await client.close()
      _ = await stage.stop(running)
      return
    }
    #expect(listing.rows.map(\.id) == ["visible"])
    let refused = try await client.call(.startCorrelated(
      request: "s",
      launch: stage.request(800),
      row: "hidden",
    ))
    guard case let .failed(said) = refused else { Issue.record("Masked launch admitted")
      await client.close()
      _ = await stage.stop(running)
      return
    }
    #expect(said.word == .refused("backend.unknown"))
    #expect(said.id == nil)
    #expect(await stage.spawner.handles.isEmpty)
    await client.close()
    pair.theyHangUp()
    _ = await stage.stop(running)
  }

  // @use-case:end config.parity.project-selection#unit-tests.running-daemon-masks-before-enumeration-and-admission

  // @use-case:config.parity.project-selection#unit-tests.invalid-project-never-serves-broader-snapshot
  @Test func `invalid project never serves broader snapshot`() async throws {
    let stage = try DaemonStage()
    try "profiles = [\"missing\"]".write(
      to: stage.root.url.appending(path: "cowork.toml"),
      atomically: true,
      encoding: .utf8,
    )
    let running = stage.start()
    let connection = await stage.attach(stage.hello(at: stage.root.url.path))
    #expect(await connection.until { $0.closes == 1 })
    guard case let .refused(message, status) = await connection.greeting
    else { Issue.record("Invalid project served")
      _ = await stage.stop(running)
      return
    }
    #expect(status == 78)
    #expect(message == "cowork: notice project.invalid_selection")
    _ = await stage.stop(running)
  }
  // @use-case:end config.parity.project-selection#unit-tests.invalid-project-never-serves-broader-snapshot
}
