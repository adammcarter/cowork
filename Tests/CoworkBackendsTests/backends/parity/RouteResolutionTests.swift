import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkBackends
@testable import CoworkDaemon
@testable import CoworkRegistry
@testable import CoworkWorkers

@Suite("backends.parity.route-resolution")
struct RouteResolutionTests {
  // @use-case:backends.parity.route-resolution#unit-tests.all-reconstruction-paths-preserve-unedited-stored-fields
  @Test func `all reconstruction paths preserve unedited stored fields`() throws {
    let original = Self.populatedRequest()
    try Self.sameFields(original, original.updating { _ in })
    try Self.sameFields(original.invocation, original.invocation.updating { _ in })
    let hello = SessionHello(
      processID: 99,
      workingDirectory: "/session",
      environment: [:],
      recordsPath: "/records",
      configurationPath: "/config",
      build: "test",
    )
    let stamped = SessionStamp(hello: hello).request(original)
    #expect(stamped.origin == hello.origin)
    try Self.sameFields(original, stamped, except: ["origin"])
    let unplaced = original.updating {
      $0.provisionWorkspace = false
      $0.invocation.workspace = nil
    }
    let fallback = SessionStamp(hello: hello).request(unplaced)
    #expect(fallback.invocation.fallbackWorkingDirectory == "/session")
    try Self.sameFields(
      unplaced.invocation,
      fallback.invocation,
      except: ["fallbackWorkingDirectory"],
      fullyPopulated: false,
    )
  }

  // @use-case:end backends.parity.route-resolution#unit-tests.all-reconstruction-paths-preserve-unedited-stored-fields

  // @use-case:backends.parity.route-resolution#unit-tests.workspace-and-inheritance-copies-preserve-stored-fields
  @Test func `workspace and inheritance copies preserve stored fields`() throws {
    let original = Self.populatedRequest()
    let lease = WorkspaceLease(path: "/new", device: 10, inode: 11)
    let placed = original.placed(in: lease)
    #expect(placed.invocation.workspace == lease.path)
    #expect(placed.inheritedWorkspace == lease)
    try Self.sameFields(
      original,
      placed,
      except: ["invocation", "inheritedWorkspace", "workspaceProvisioned"],
    )
    try Self.sameFields(original.invocation, placed.invocation, except: ["workspace"])
    var record = Record(
      id: DaemonStage.id(504),
      backend: "c",
      intent: "prior",
      origin: Origin(session: "old"),
      startedAt: Date(),
    )
    record.launchFacts = LaunchFacts(
      isolatedHome: original.inheritedIsolatedHome,
      standingPresent: false,
      backendFingerprint: "frozen",
      workers: "attached",
    )
    let inherited = original.inheriting(
      record,
      handle: "new-handle",
      proven: false,
      acknowledged: nil,
    )
    #expect(inherited.invocation.resume == "new-handle")
    #expect(inherited.inheritedStandingPresence == false)
    #expect(inherited.predecessorInheritanceProven == false)
    try Self.sameFields(
      original,
      inherited,
      except: [
        "invocation",
        "inheritedStandingPresence",
        "predecessorInheritanceProven",
        "continuationAttempt",
        "inheritedContinuationWitness",
      ],
    )
    try Self.sameFields(original.invocation, inherited.invocation, except: ["resume"])
  }

  // @use-case:end backends.parity.route-resolution#unit-tests.workspace-and-inheritance-copies-preserve-stored-fields

  // @use-case:backends.parity.route-resolution#unit-tests.launch-and-next-turn-copies-preserve-stored-fields
  @Test func `launch and next turn copies preserve stored fields`() throws {
    let original = Self.populatedRequest()
    let noStanding = original.updating { $0.standingText = nil }
    let prepared = noStanding.invocationForLaunch
    #expect(!prepared.hasStandingText)
    try Self.sameFields(original.invocation, prepared, except: ["hasStandingText"])
    let session = SessionInvocation(
      row: BackendFixtures.cli(),
      request: original.invocation,
      spec: ProcessSpec(
        executable: "/bin/true",
        arguments: [],
        environment: [:],
      ),
      extraArguments: [],
    )
    let next = session.requestForTurn(
      ConversationFrame(turn: 2, message: "new task"),
      continuation: "next",
    )
    #expect(next.task == "new task")
    #expect(next.resume == "next")
    try Self.sameFields(original.invocation, next, except: ["task", "resume"])
  }

  // @use-case:end backends.parity.route-resolution#unit-tests.launch-and-next-turn-copies-preserve-stored-fields

  // @use-case:backends.parity.route-resolution#unit-tests.routing-preserves-every-populated-launch-field
  @Test func `routing preserves every populated launch field`() throws {
    let original = Self.populatedRequest()
    let route = try RouteResolver().resolve(
      "c/after", in: MockScriptedConfiguration.oneRow(BackendFixtures.cli()),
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

  // @use-case:end backends.parity.route-resolution#unit-tests.routing-preserves-every-populated-launch-field

  // @use-case:backends.parity.route-resolution#unit-tests.whole-names-and-bare-cli-provider-coexist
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

  // @use-case:end backends.parity.route-resolution#unit-tests.whole-names-and-bare-cli-provider-coexist

  // @use-case:backends.parity.route-resolution#unit-tests.load-refuses-only-model-aware-ambiguity
  @Test(arguments: [
    false,
    true,
  ]) func `load refuses only model aware ambiguity`(_ modelAware: Bool) throws {
    let doc = try TOMLDocumentReader().read("""
    schema = 1
    [cli.local]
    approval = "auto"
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

  // @use-case:end backends.parity.route-resolution#unit-tests.load-refuses-only-model-aware-ambiguity

  // @use-case:backends.parity.route-resolution#unit-tests.routes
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

  // @use-case:end backends.parity.route-resolution#unit-tests.routes

  // @use-case:backends.parity.route-resolution#unit-tests.fronting-launch-carries-selection
  @Test func `fronting launch carries selection`() async throws {
    var row = BackendFixtures.cli()
    row.providers = ["p"]
    let config = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      providers: ["p": Provider(kind: .openAICompatible, baseURL: "https://example.invalid")],
      clis: ["front": row],
    )
    let cli = MockControlledLaunchers(records: MemoryRecordStore())
    let provider = MockControlledLaunchers(records: MemoryRecordStore())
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
  // @use-case:end backends.parity.route-resolution#unit-tests.fronting-launch-carries-selection
}

private extension RouteResolutionTests {
  static func sameFields<T: Encodable>(
    _ before: T, _ after: T, except changed: Set<String> = [], fullyPopulated: Bool = true,
  ) throws {
    let left = try #require(JSONSerialization
      .jsonObject(with: JSONEncoder().encode(before)) as? [String: NSObject])
    let right = try #require(JSONSerialization
      .jsonObject(with: JSONEncoder().encode(after)) as? [String: NSObject])
    let stored = Set(Mirror(reflecting: before).children.compactMap(\.label))
    if fullyPopulated {
      #expect(Set(left.keys) == stored, "Every optional field must be populated by this fixture")
    }
    for key in stored.subtracting(changed) {
      #expect(left[key] == right[key], "Copy dropped or changed \(key)")
    }
  }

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
        standingDirectory: "/records/standing/d",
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
      continuationAttempt: ContinuationAttempt(
        predecessor: DaemonStage.id(502),
        handleSent: "sent",
      ),
      inheritedContinuationWitness: .proven,
      role: RoleProvenance(name: "role_review", origin: "/roles/review.role", digest: "sha256:ab"),
      approval: .bypass,
    )
  }
}
