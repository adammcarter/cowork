import CoworkConfig
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.a-new-transcript-is-announced", .timeLimit(.minutes(1)))
struct ANewTranscriptIsAnnouncedTests {
  // @use-case:tools.sdk-session.a-new-transcript-is-announced#unit-tests.advertised-and-honoured
  @Test
  func `resources are advertised with list changes, and a listen stream is honoured for them`(
  ) async throws {
    let daemon = MockTaskDaemon()
    let (rig, _) = try Self.session(daemon)

    let discovered = await rig.request("server/discover")
    let acknowledged = await Self.listen(on: rig)

    #expect(discovered["result"]["capabilities"]["resources"]["listChanged"] == true)
    #expect(acknowledged["notifications"]["resourcesListChanged"] == true)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-new-transcript-is-announced#unit-tests.advertised-and-honoured

  // @use-case:tools.sdk-session.a-new-transcript-is-announced#unit-tests.start-announced
  @Test(arguments: Self.starts)
  func `a dispatch started as a task is announced once, on the listen stream, before its answer`(
    tool: String?,
    arguments: JSON,
  ) async throws {
    let daemon = MockTaskDaemon()
    let (rig, role) = try Self.session(daemon)
    _ = await Self.listen(on: rig)

    let id = JSON.string(UUID().uuidString)
    rig.send(tool ?? role, id: id, arguments: arguments)
    _ = await rig.response(id: id)

    let notices = Self.notices(in: rig)
    #expect(notices.count == 1)
    #expect(notices.first?["params"]["_meta"]["io.modelcontextprotocol/subscriptionId"]
      == Self.stream)
    let noticed = try #require(Self.position(of: Self.isNotice, in: rig))
    let answered = try #require(Self.position(
      of: { $0["id"] == id && $0["method"] == nil },
      in: rig,
    ))
    #expect(noticed < answered, "the notice goes out before the call's answer")
    #expect(await daemon.launched.count == 1, "the dispatch exists when it is announced")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-new-transcript-is-announced#unit-tests.start-announced

  // @use-case:tools.sdk-session.a-new-transcript-is-announced#unit-tests.nothing-new-nothing-announced
  @Test(arguments: [false, true])
  func `a reply to a dispatch it has, or a refused launch, announces nothing`(
    isLaunchRefused: Bool,
  ) async throws {
    let daemon = MockTaskDaemon()
    if isLaunchRefused {
      await daemon.refuseLaunch()
    }
    let (rig, _) = try Self.session(daemon)
    _ = await Self.listen(on: rig)

    let reply = isLaunchRefused
      ? await rig.call("dispatch_start", arguments: Self.launch)
      : await rig.call("dispatch_reply", arguments: Self.reply)

    #expect(reply["result"] != .null)
    #expect(Self.notices(in: rig).isEmpty)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.a-new-transcript-is-announced#unit-tests.nothing-new-nothing-announced
}

private extension ANewTranscriptIsAnnouncedTests {
  static let stream: JSON = "listen-resources"

  static let launch: JSON = [
    "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

  static let reply: JSON = [
    "id": .string(MockTaskDaemon.dispatch.value), "message": "go on", "expected_turn_id": 1,
  ]

  /// The calls that start a dispatch; a nil tool stands for the session's role tool.
  static let starts: [(String?, JSON)] = [
    ("dispatch_start", launch),
    (
      "dispatch_resume",
      [
        "id": .string(MockTaskDaemon.dispatch.value),
        "task": "Carry on",
        "intent": "Carry on",
        "workspace": .null,
      ],
    ),
    (nil, ["backend": "backend", "brief": "the parser", "intent": "Review", "workspace": .null]),
  ]

  /// A session serving the read, write and one role tool, for a client that
  /// runs tasks, and that role tool's name.
  static func session(_ daemon: MockTaskDaemon) throws -> (ServedSessionRig, String) {
    let role = try RoleTemplate.parse("""
    name = "review"
    description = "Review code"
    [[slot]]
    name = "brief"
    description = "What to review"
    ---
    Review {brief}
    """, project: false)
    let clock = ManualClock()
    let session = ToolsRig.hello.origin.session
    let rig = ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock)
        + roleTools([role], daemon: daemon, session: session, clock: clock),
      declaringTasks: true,
      clock: clock,
    )
    return (rig, role.toolName)
  }

  /// Opens a listen stream for resource list changes, as Claude Code does on
  /// connecting, and returns what its acknowledgement honours.
  static func listen(on rig: ServedSessionRig) async -> JSON {
    rig.send("subscriptions/listen", id: stream, params: [
      "notifications": ["resourcesListChanged": true],
    ])
    await rig.output.until { _ in
      rig.messages.contains { isAcknowledgement($0) || ($0["id"] == stream && $0["method"] == nil) }
    }
    return rig.messages.first(where: isAcknowledgement)?["params"] ?? .null
  }

  static func isAcknowledgement(_ message: JSON) -> Bool {
    message["method"] == "notifications/subscriptions/acknowledged"
  }

  static func isNotice(_ message: JSON) -> Bool {
    message["method"] == "notifications/resources/list_changed"
  }

  static func notices(in rig: ServedSessionRig) -> [JSON] {
    rig.messages.filter(isNotice)
  }

  static func position(
    of matching: (JSON) -> Bool,
    in rig: ServedSessionRig,
  ) -> Int? {
    rig.messages.firstIndex(where: matching)
  }
}
