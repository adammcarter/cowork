import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

/// The note rides on the answers a caller already reads — a started
/// dispatch's, a status, a list — beside their fields, and the session says it
/// once on its diagnostics, the first time it sees it.
@Suite(
  "daemon.configuration.an-attached-session-is-told-its-file-has-changed",
  .timeLimit(.minutes(1)),
)
struct AnAttachedSessionIsToldItsFileHasChangedTests {
  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.status-list-and-a-started-dispatchs-answer-carry-the-note
  @Test
  func `a started dispatch's answer, its status and the list carry the note`() async throws {
    let daemon = MockTaskDaemon()
    await daemon.configurationOnDisk(.stale)
    await daemon.reckon(.ended(Self.ending))

    let answers = try await Self.answers(daemon)

    for (tool, answer) in answers {
      #expect(answer["structuredContent"]["configuration"] == Self.note, "\(tool)")
    }
    for tool in ["task", "dispatch_status"] {
      let answer = try #require(answers[tool])
      #expect(try Self.json(answer)["configuration"] == Self.note, "\(tool)'s text view")
      #expect(answer["structuredContent"]["answer"] == "done.")
    }
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.status-list-and-a-started-dispatchs-answer-carry-the-note

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-file-that-has-not-changed-and-loads-earns-no-note
  @Test(arguments: [ConfigurationStanding.current, .unloadable, .unknown, nil])
  func `a file that has not changed, or will not load, or cannot be read, earns no note`(
    standing: ConfigurationStanding?,
  ) async throws {
    let daemon = MockTaskDaemon()
    if let standing {
      await daemon.configurationOnDisk(standing)
    }
    await daemon.reckon(.ended(Self.ending))

    let answers = try await Self.answers(daemon)

    for (tool, answer) in answers {
      #expect(answer["structuredContent"]["configuration"] == .null, "\(tool)")
      #expect(answer["structuredContent"] != .null, "\(tool) still answers")
    }
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-file-that-has-not-changed-and-loads-earns-no-note

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.the-session-says-the-notice-once
  @Test func `the session says configuration.changed_since_attach once`() async {
    let daemon = MockTaskDaemon()
    await daemon.configurationOnDisk(.stale)
    let rig = Self.rig(daemon, clock: ManualClock())

    for _ in 0 ..< 3 {
      _ = await rig.call("dispatch_status", arguments: Self.status)
      _ = await rig.call("dispatch_list", arguments: ["scope": "global"])
    }

    #expect(await rig.diagnostics.count("configuration.changed_since_attach") == 1)
    let line = await rig.diagnostics.lines
      .first { $0.contains("configuration.changed_since_attach") }
    #expect(line == "cowork: notice configuration.changed_since_attach applies-on=reconnect")
    await rig.close()
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.the-session-says-the-notice-once
}

private extension AnAttachedSessionIsToldItsFileHasChangedTests {
  static let note: JSON = [
    "state": "stale",
    "applies-on": "reconnect",
    "notice": "configuration.changed_since_attach",
  ]

  static let ending = Ending(
    state: .succeeded,
    at: Date(timeIntervalSince1970: 3000),
    answer: "done.",
  )

  static let launch: JSON = [
    "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

  static var status: JSON {
    ["id": .string(MockTaskDaemon.dispatch.value)]
  }

  static func rig(_ daemon: MockTaskDaemon, clock: ManualClock) -> ServedSessionRig {
    let session = ToolsRig.hello.origin.session
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock),
      declaringTasks: true,
      clock: clock,
    )
  }

  /// What a started dispatch's finished task carries, and what status and
  /// list answer after.
  static func answers(_ daemon: MockTaskDaemon) async throws -> [String: JSON] {
    let clock = ManualClock()
    let rig = rig(daemon, clock: clock)
    let created = await rig.call("dispatch_start", arguments: launch)
    let id = try #require(created["result"]["taskId"].string ?? created["result"]["task"]["taskId"]
      .string)
    let finished = await rig.settled(task: id, clock: clock, daemon: daemon)
    let status = await rig.call("dispatch_status", arguments: Self.status)
    let list = await rig.call("dispatch_list", arguments: ["scope": "global"])
    await rig.close()
    return [
      "task": finished["result"],
      "dispatch_status": status["result"],
      "dispatch_list": list["result"],
    ]
  }

  static func text(_ answer: JSON) -> String {
    answer["content"].array?.last { $0["type"] == "text" }?["text"].string ?? ""
  }

  /// The text view read back as JSON.
  static func json(_ answer: JSON) throws -> JSON {
    try JSONDecoder().decode(JSON.self, from: Data(text(answer).utf8))
  }
}
