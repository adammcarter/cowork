//: @use-case:backends.parity.route_resolution
import CoworkBackends
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Testing
import TestSupport

@Suite("backends.parity.route_resolution")
struct RouteResolutionTests {
  @Test func routes() throws {
    var row = BackendFixtures.cli()
    row.providers = ["p"]
    let config = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      providers: ["p": Provider(kind: .openAICompatible, baseURL: "https://example.invalid")],
      clis: ["front": row, "plain": BackendFixtures.cli()],
    )
    let resolver = RouteResolver()
    #expect(try resolver.resolve("plain", in: config).model == nil)
    #expect(try resolver.resolve("plain/a/b", in: config).model == "a/b")
    #expect(try resolver.resolve("p/模型", in: config).provider == "p")
    let route = try resolver.resolve("front/p/model", in: config)
    #expect(route.provider == "p")
    #expect(route.model == "p/model")
    #expect(route.row == "front")
    for name in ["front", "front/p", "front/other/m", "p", "p/", "/m", "unknown/m"] {
      #expect(throws: (any Error).self) { try resolver.resolve(name, in: config) }
    }
  }

  @Test func `fronting launch carries selection`() async throws {
    var row = BackendFixtures.cli()
    row.providers = ["p"]
    let config = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      providers: ["p": Provider(kind: .openAICompatible, baseURL: "https://example.invalid")],
      clis: ["front": row],
    )
    let cli = ControlledLaunchers(records: MemoryRecordStore())
    let provider = ControlledLaunchers(records: MemoryRecordStore())
    let launcher = routedLauncher(configuration: config, cli: cli, provider: provider)
    let handle = try await launcher.launch(
      LaunchRequest(
        id: DaemonStage.id(502),
        intent: "front",
        origin: Origin(session: "s"),
        invocation: InvocationRequest(
          task: "q",
          model: "p/m",
        ),
      ),
      as: "front",
    )
    let request = try #require(await cli.requests.first)
    #expect(request.provider == "p")
    #expect(request.invocation.model == "p/m")
    #expect(await provider.requests.isEmpty)
    await handle.cancel()
  }
}

//: @use-case:end backends.parity.route_resolution
