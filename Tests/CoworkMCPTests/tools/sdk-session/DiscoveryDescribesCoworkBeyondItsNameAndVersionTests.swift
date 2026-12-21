import CoworkContract
import CoworkToolKit
import CoworkTools
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version",
  .timeLimit(.minutes(1)),
)
struct DiscoveryDescribesCoworkBeyondItsNameAndVersionTests {
  // @use-case:tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#unit-tests.caller-identity
  @Test
  func `a caller's discovery names cowork, says what it does, links home and draws it`() async {
    let rig = Self.session()

    let identity = await Self.identity(rig.request("server/discover"))

    #expect(identity["name"] == "cowork")
    #expect(identity["version"] == .string(CoworkVersion.current))
    #expect(identity["title"] == "cowork")
    #expect(identity["description"] == "Cowork dispatches work to other agents and watches it.")
    #expect(identity["websiteUrl"] == "https://github.com/adammcarter/cowork")
    #expect(identity["icons"] == [ToolFamily.parent.icon.entry])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#unit-tests.caller-identity

  // @use-case:tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#unit-tests.worker-identity
  @Test
  func `a worker's discovery answers the very same identity as the caller's`() async {
    let caller = Self.session()
    let worker = WorkerRig()

    let callers = await Self.identity(caller.request("server/discover"))
    let workers = await Self.identity(worker.request("server/discover"))

    #expect(workers["title"] == "cowork")
    #expect(workers["icons"].array?.count == 1)
    #expect(workers == callers)
    await caller.close()
    worker.hangUpInput()
    await worker.ended()
  }

  // @use-case:end tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#unit-tests.worker-identity

  // @use-case:tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#unit-tests.repeated-and-small
  @Test
  func `every result repeats the identity, and its icon is an inline SVG of at most 2 KiB`(
  ) async throws {
    let rig = Self.session()

    let discovered = await Self.identity(rig.request("server/discover"))
    let listed = await rig.request("tools/list")["result"]["_meta"][Self.metaKey]

    #expect(listed == discovered)
    let icon = try #require(listed["icons"].array?.first)
    let source = try #require(icon["src"].string)
    #expect(source.hasPrefix("data:image/svg+xml;base64,"))
    #expect(source.utf8.count <= 2048)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#unit-tests.repeated-and-small
}

private extension DiscoveryDescribesCoworkBeyondItsNameAndVersionTests {
  static let metaKey = "io.modelcontextprotocol/serverInfo"

  /// A caller's session serving the read tools.
  static func session() -> ServedSessionRig {
    let daemon = MockTaskDaemon()
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: ToolsRig.hello.origin.session),
    )
  }

  /// The identity a discovery answer carries in its `_meta`.
  static func identity(_ discovered: JSON) -> JSON {
    discovered["result"]["_meta"][metaKey]
  }
}
