//: @use-case:backends.parity.route_resolution
import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkBackends

@Suite("backends.parity.route_resolution")
struct RouteResolutionTests {
  @Test func `routing preserves every populated launch field`() throws {
    let original = Self.populatedRequest()
    let route = try RouteResolver().resolve(
      "c/after", in: ScriptedConfiguration.oneRow(BackendFixtures.cli()),
    )
    let routed = RoutedRequest.make(original, route: route)
    let encoder = JSONEncoder()
    let before = try #require(JSONSerialization.jsonObject(with: encoder.encode(original))
      as? [String: NSObject])
    var after = try #require(JSONSerialization.jsonObject(with: encoder.encode(routed))
      as? [String: NSObject])
    #expect(routed.provider == nil)
    #expect(routed.invocation.model == "after")
    after["provider"] = before["provider"]
    var invocation = try #require(after["invocation"] as? [String: NSObject])
    invocation["model"] = "before" as NSString
    after["invocation"] = invocation as NSDictionary
    // Reflection forces a new field to be populated here, even if Codable omits nil.
    let fields = Set(Mirror(reflecting: original).children.compactMap(\.label))
    #expect(Set(before.keys) == fields)
    for field in fields.sorted() {
      #expect(after[field] == before[field], "routing changed \(field)")
    }
  }

  @Test func `whole names and bare CLI provider coexist`() throws {
    let config = Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      providers: ["local": Provider(kind: .openAICompatible, baseURL: "https://example.invalid")],
      clis: ["local": BackendFixtures.cli(), "local/exact": BackendFixtures.cli()],
    )
    let resolver = RouteResolver()
    #expect(try !resolver.resolve("local", in: config).endpoint)
    #expect(try resolver.resolve("local/model", in: config).endpoint)
    let exact = try resolver.resolve("local/exact", in: config)
    #expect(exact.row == "local/exact")
    #expect(exact.model == nil)
    #expect(!exact.endpoint)
  }

  @Test(arguments: [
    false,
    true,
  ]) func `load refuses only model aware ambiguity`(_ modelAware: Bool) throws {
    let doc = try TOMLDocumentReader().read("""
    schema = 1
    [cli.local]
    executable = "/bin/cat"
    args = []
    task_delivery = "stdin_raw"
    output = "raw"
    verdict = "exit_code"
    \(modelAware ? "model_args = [\"{model}\"]" : "")
    [provider.local]
    kind = "openai_compatible"
    base_url = "https://example.invalid"
    """)
    switch V1Loader().load(doc) {
    case .loaded: #expect(!modelAware)
    case let .refused(faults):
      #expect(modelAware)
      #expect(faults.contains { $0.path == "cli.local.model_args" })
    }
  }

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
    for name in [
      "front",
      "front/p",
      "front/other/m",
      "p",
      "p/",
      "/m",
      "unknown/m",
    ] {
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

private extension RouteResolutionTests {
  static func populatedRequest() -> LaunchRequest {
    LaunchRequest(
      id: DaemonStage.id(503),
      intent: "all fields",
      origin: Origin(session: "owner"),
      invocation: InvocationRequest(
        task: "雪 task",
        model: "before",
        effort: "low",
        workspace: "/workspace",
        resume: "thread",
        hasStandingText: true,
        fallbackWorkingDirectory: "/fallback",
      ),
      provider: "before",
      toolServers: [ToolServerRequest(name: "x")],
      standingText: "standing",
      workspaceProvisioned: true,
      conversation: .streamJSON,
      tags: ["tag"],
      workers: .detached,
      attachmentProvenance: .explicit,
      teardown: TeardownPolicy(command: ["/bin/true"], on: ["succeeded"]),
      provisionWorkspace: true,
      acknowledgeChangedBackend: BackendTransition(
        predecessor: DaemonStage.id(501),
        predecessorFingerprint: "old",
        currentFingerprint: "new",
      ),
      inheritedStandingPresence: true,
      toolServersSpecified: true,
      inheritedIsolatedHome: IsolatedHomeLease(path: "/home", device: 2, inode: 3),
      inheritedWorkspace: WorkspaceLease(path: "/workspace", device: 4, inode: 5),
      workspaceSpecified: true,
      requireProvenInheritance: true,
      predecessorInheritanceProven: true,
    )
  }
}

//: @use-case:end backends.parity.route_resolution
