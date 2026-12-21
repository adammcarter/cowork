import CoworkContract
import CoworkFailures
import CoworkToolKit
import CoworkTools
import Foundation
import MCP
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.a-callers-session-serves-coworks-skills",
  .timeLimit(.minutes(1)),
)
struct ACallersSessionServesCoworksSkillsTests {
  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.golden-declared
  @Test
  func `a caller's discovery declares the skills extension`() async {
    let rig = ToolsRig()

    let discovered = await rig.request("server/discover")

    #expect(discovered["result"]["capabilities"]["extensions"][Self.extensionID].object != nil)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.golden-declared

  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.golden-listed
  @Test
  func `skills list names the three with their name, description, digest and size`() async throws {
    let rig = try await SDKClientRig.connected()

    let listed = try await rig.client.listSkills()

    #expect(listed.skills.map(\.name) == Self.names)
    #expect(listed.nextCursor == nil)
    for (skill, name) in zip(listed.skills, Self.names) {
      let shipped = try Self.shipped(name)
      #expect(skill.uri == Self.address(name))
      #expect(skill.description == Self.description(in: shipped))
      guard case let .manifest(files) = skill.resources else {
        Issue.record("\(name) has no manifest")
        continue
      }
      #expect(files.map(\.uri) == [Self.address(name)])
      #expect(files.first?.size == shipped.count)
      #expect(files.first?.digest == SkillResource.digest(of: shipped))
    }
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.golden-listed

  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.golden-same-bytes
  @Test(arguments: Self.names)
  func `each SKILL.md reads by its address as the checkout's file`(name: String) async throws {
    let rig = ToolsRig()

    let read = await rig.request("resources/read", params: ["uri": .string(Self.address(name))])

    let contents = read["result"]["contents"]
    #expect(contents.array?.count == 1)
    #expect(contents[0]["uri"].string == Self.address(name))
    #expect(contents[0]["mimeType"] == "text/markdown")
    let text = try #require(contents[0]["text"].string)
    #expect(try Data(text.utf8) == (Self.shipped(name)))
    #expect(await rig.daemon.recordedAsks.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.golden-same-bytes

  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.worker-serves-none
  @Test
  func `a worker's session declares no skills extension and refuses skills list`() async {
    let rig = WorkerRig()

    let discovered = await rig.request("server/discover")
    let listed = await rig.request("skills/list")
    let read = await rig.request(
      "resources/read",
      params: ["uri": .string(Self.address(Self.names[0]))],
    )

    #expect(discovered["result"]["capabilities"] != .null)
    #expect(discovered["result"]["capabilities"]["extensions"][Self.extensionID] == .null)
    #expect(listed["error"]["code"] == -32601)
    #expect(read["result"] == .null)
    rig.hangUpInput()
    await rig.ended()
  }

  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.worker-serves-none

  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.no-daemon
  @Test(arguments: Self.unavailableDaemons)
  func `skills list and a skill read answer whatever the daemon does`(
    daemon: @Sendable () async -> any DaemonCalling,
  ) async throws {
    let rig = await ServedSessionRig(daemon: daemon(), handlers: [])

    let listed = await rig.request("skills/list")
    let read = await rig.request(
      "resources/read",
      params: ["uri": .string(Self.address(Self.names[1]))],
    )

    #expect(listed["result"]["skills"].array?
      .compactMap { $0["frontmatter"]["name"].string } == Self.names)
    let text = try #require(read["result"]["contents"][0]["text"].string)
    #expect(try Data(text.utf8) == (Self.shipped(Self.names[1])))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.no-daemon

  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.unchanged-listing
  @Test
  func `resources list names only the transcripts, under cowork's own cursor`() async throws {
    let caller = ToolsRig()
    let worker = WorkerRig()
    for daemon in [caller.daemon, worker.daemon] {
      await daemon.setResult(Self.listed)
    }

    let listed = await caller.request("resources/list")
    let unserved = await worker.request("resources/list")

    let uris = listed["result"]["resources"].array?.compactMap { $0["uri"].string } ?? []
    #expect(!uris.isEmpty)
    #expect(uris.allSatisfy { $0.hasPrefix("cowork://dispatch/") })
    #expect(try #require(listed["result"]["nextCursor"].string).hasPrefix("cw1_"))
    #expect(listed["result"]["resources"] == unserved["result"]["resources"])
    await caller.close()
    worker.hangUpInput()
    await worker.ended()
  }

  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.unchanged-listing

  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.unchanged-transcript-read
  @Test
  func `a transcript reads exactly as on a session that serves no skills`() async {
    let caller = ToolsRig()
    let worker = WorkerRig()
    for daemon in [caller.daemon, worker.daemon] {
      await daemon.setResult(.output(Self.page))
    }

    let read = await caller.request("resources/read", params: ["uri": .string(Self.transcript)])
    let unserved = await worker.request("resources/read", params: ["uri": .string(Self.transcript)])

    #expect(read["result"]["contents"][0]["uri"].string == Self.transcript)
    #expect(read["result"]["contents"] == unserved["result"]["contents"])
    await caller.close()
    worker.hangUpInput()
    await worker.ended()
  }

  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.unchanged-transcript-read

  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.bad-refused
  @Test(arguments: Self.refusedAsks)
  func `an address that is no skill, or a skill file that does not exist, is refused`(
    method: String,
    uri: String,
  ) async throws {
    let rig = ToolsRig()

    let reply = await rig.request(method, params: ["uri": .string(uri)])

    #expect(reply["result"] == .null)
    #expect(reply["error"]["code"] == -32602)
    let message = try #require(reply["error"]["message"].string)
    #expect(message.hasPrefix(Self.refusal(of: method)), "\(message)")
    #expect(await rig.daemon.recordedAsks.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.bad-refused

  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.fixed-same-listing
  @Test
  func `two sessions list the same skills`() async {
    let one = ToolsRig()
    let other = ToolsRig()

    let first = await one.request("skills/list")
    let second = await other.request("skills/list")

    #expect(first["result"]["skills"].array?.count == 3)
    #expect(first["result"]["skills"] == second["result"]["skills"])
    await one.close()
    await other.close()
  }

  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.fixed-same-listing

  // @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.fixed-names-only-real-tools
  @Test(arguments: Self.names)
  func `every tool a served skill names is a tool in cowork's registry`(name: String) async throws {
    let registry = await Self.registry()
    let rig = ToolsRig()

    let read = await rig.request("resources/read", params: ["uri": .string(Self.address(name))])

    let text = try #require(read["result"]["contents"][0]["text"].string)
    let named = Self.toolShaped(text)
    #expect(!named.isEmpty, "the skill names at least one tool")
    #expect(named.subtracting(registry).isEmpty)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#unit-tests.fixed-names-only-real-tools
}

private extension ACallersSessionServesCoworksSkillsTests {
  static let extensionID = "io.modelcontextprotocol/skills"

  /// cowork's three skills, in the order they are listed.
  static let names = ["cowork-dispatch", "cowork-setup", "cowork-workers"]

  static let transcript = "cowork://dispatch/\(ToolsRig.id)/stdout"

  /// Each refusal as it is answered, both invalid params: skills/get of an
  /// address that is no skill in the SDK's words; a read of a skill file that
  /// does not exist falls through to cowork's transcript reader, in its words.
  static let refusedAsks: [(String, String)] = [
    ("skills/get", "skill://no-such-skill/SKILL.md"),
    ("skills/get", "cowork://dispatch/\(ToolsRig.id)/stdout"),
    ("resources/read", "skill://cowork-dispatch/missing.md"),
    ("resources/read", "skill://no-such-skill/SKILL.md"),
  ]

  /// How each method's refusal opens.
  static func refusal(of method: String) -> String {
    method == "skills/get"
      ? "Invalid params: Not a skill: "
      : "Invalid transcript URI or resource cursor"
  }

  /// A daemon that will not take the session, one going away, and one that
  /// fails every ask.
  static let unavailableDaemons: [@Sendable () async -> any DaemonCalling] = [
    {
      let daemon = MockTaskDaemon()
      await daemon.refuseSession(.refused(message: "no", status: 78))
      return daemon
    },
    {
      let daemon = MockTaskDaemon()
      await daemon.refuseSession(.retiring(reason: "new build"))
      return daemon
    },
    { MockFailingDaemon(throwing: CancellationError()) },
  ]

  static var listed: RegistryResult {
    .listed(token: "snap", records: [ToolsRig.record], nextOffset: 25, refusals: [])
  }

  static var page: OutputPage {
    OutputPage(
      bytes: Data("hello\n".utf8),
      offset: 0,
      nextOffset: nil,
      droppedBytes: 0,
      sealed: true,
    )
  }

  static func address(_ name: String) -> String {
    "skill://\(name)/SKILL.md"
  }

  /// skills/<name>/SKILL.md as this checkout holds it.
  static func shipped(_ name: String) throws -> Data {
    var root = URL(filePath: #filePath)
    for _ in 0 ..< 5 {
      root.deleteLastPathComponent()
    }
    return try Data(contentsOf: root.appending(path: "skills/\(name)/SKILL.md"))
  }

  /// The frontmatter's one-line description.
  static func description(in document: Data) -> String? {
    String(decoding: document, as: UTF8.self)
      .split(separator: "\n")
      .first { $0.hasPrefix("description: ") }
      .map { String($0.dropFirst("description: ".count)) }
  }

  /// The words shaped like one of cowork's tool names: `dispatch_…`,
  /// `backend_…` and `…_parent`.
  static func toolShaped(_ text: String) -> Set<String> {
    Set(text.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init)).filter {
      $0.hasPrefix("dispatch_") || $0.hasPrefix("backend_") || $0.hasSuffix("_parent")
    }
  }

  /// Every tool cowork serves, a caller's and a worker's, as each lists them.
  static func registry() async -> Set<String> {
    let daemon = MockTaskDaemon()
    let session = ToolsRig.hello.origin.session
    let caller = ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: ManualClock()),
    )
    let worker = WorkerRig()
    let callers = await caller.request("tools/list")["result"]["tools"]
    let workers = await worker.request("tools/list")["result"]["tools"]
    await caller.close()
    worker.hangUpInput()
    await worker.ended()
    return Set([callers, workers].flatMap { $0.array?.compactMap { $0["name"].string } ?? [] })
  }
}
