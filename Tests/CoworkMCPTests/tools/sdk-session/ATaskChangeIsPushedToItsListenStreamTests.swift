import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream", .timeLimit(.minutes(1)))
struct ATaskChangeIsPushedToItsListenStreamTests {
  // @use-case:tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.acknowledged
  @Test
  func `a listen stream naming a launch's task is acknowledged with that task`() async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)
    let id = try await Self.launched(on: rig, daemon)

    let acknowledged = await Self.listen(to: id, on: rig)

    #expect(acknowledged["notifications"]["taskIds"] == [.string(id)])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.acknowledged

  // @use-case:tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.status-message-pushed
  @Test
  func `a working task's new status message is pushed on the stream`() async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: clock)
    let id = try await Self.launched(on: rig, daemon)
    _ = await Self.listen(to: id, on: rig)
    await rig.diagnostics.said("worker.spawned")

    await daemon.faultSettlement("settlement.faulted")
    await clock.advance(by: .seconds(2), onceParked: 2)
    let pushed = await Self.pushed(about: id, on: rig) {
      $0["statusMessage"].string?.hasSuffix(" · settlement.faulted") == true
    }

    #expect(pushed["params"]["status"] == "working")
    #expect(pushed["params"]["_meta"][Self.subscription] == Self.stream(id))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.status-message-pushed

  // @use-case:tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.completion-pushed
  @Test
  func `a task that completes is pushed on the stream with its result`() async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: clock)
    let id = try await Self.launched(on: rig, daemon)
    _ = await Self.listen(to: id, on: rig)

    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    await clock.advance(by: .seconds(2), onceParked: 2)
    let pushed = await Self.pushed(about: id, on: rig) { $0["status"] == "completed" }

    #expect(pushed["params"]["result"]["structuredContent"]["wait"]["reason"] == "ended")
    #expect(pushed["params"]["_meta"][Self.subscription] == Self.stream(id))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.completion-pushed

  // @use-case:tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.cancel-pushed
  @Test
  func `a task cancelled through tasks cancel is pushed on the stream`() async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)
    let id = try await Self.launched(on: rig, daemon)
    _ = await Self.listen(to: id, on: rig)

    let cancelled = await rig.request("tasks/cancel", params: ["taskId": .string(id)])
    let pushed = await Self.pushed(about: id, on: rig) { $0["status"] == "cancelled" }

    #expect(cancelled["error"] == .null)
    #expect(pushed["params"]["statusMessage"] == "The task was cancelled")
    #expect(pushed["params"]["_meta"][Self.subscription] == Self.stream(id))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.cancel-pushed

  // @use-case:tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.never-created-is-not-pushed
  @Test
  func `a task this process never created is acknowledged, yet its ending is not pushed`(
  ) async throws {
    let daemon = MockTaskDaemon()
    try await daemon.keep(Self.note())
    let rig = Self.session(daemon)

    let acknowledged = await Self.listen(to: Self.keptTask, on: rig)
    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    let read = await rig.request("tasks/get", params: ["taskId": .string(Self.keptTask)])

    #expect(acknowledged["notifications"]["taskIds"] == [.string(Self.keptTask)])
    #expect(read["result"]["status"] == "completed")
    #expect(Self.notices(about: Self.keptTask, in: rig).isEmpty)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#unit-tests.never-created-is-not-pushed
}

private extension ATaskChangeIsPushedToItsListenStreamTests {
  static let subscription = "io.modelcontextprotocol/subscriptionId"
  static let keptTask = "c2Vzc2lvbi10YXNrLW9uZQ"

  static let launch: JSON = [
    "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

  /// A parent session through the SDK, its diagnostics said where a test can
  /// wait on them.
  static func session(
    _ daemon: MockTaskDaemon,
    clock: ManualClock = ManualClock(),
  ) -> ServedSessionRig {
    let session = ToolsRig.hello.origin.session
    let lines = MemoryDiagnosticLines()
    let failures = SessionFailureLines(lines: lines)
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session, failures: failures)
        + writeTools(daemon: daemon, session: session, clock: clock, failures: failures),
      declaringTasks: true,
      clock: clock,
      diagnostics: lines,
    )
  }

  static func note() throws -> TaskNote {
    try TaskNote(
      task: #require(TaskID(keptTask)),
      dispatch: MockTaskDaemon.dispatch,
      watch: .launch,
      session: ToolsRig.hello.origin.session,
      createdAt: Date(timeIntervalSince1970: 1000),
    )
  }

  /// Starts one dispatch as a task and returns the task's id.
  static func launched(
    on rig: ServedSessionRig,
    _ daemon: MockTaskDaemon,
  ) async throws -> String {
    let created = await rig.call("dispatch_start", arguments: launch)
    let id = try #require(created["result"]["taskId"].string)
    await daemon.asked("readTask", times: 1)
    return id
  }

  static func stream(_ id: String) -> JSON {
    .string("listen-\(id)")
  }

  /// Opens a listen stream naming task `id` and returns what its
  /// acknowledgement honours.
  static func listen(
    to id: String,
    on rig: ServedSessionRig,
  ) async -> JSON {
    rig.send("subscriptions/listen", id: stream(id), params: [
      "notifications": ["taskIds": [.string(id)]],
    ])
    await rig.output.until { _ in
      rig.messages
        .contains { isAcknowledgement($0) || ($0["id"] == stream(id) && $0["method"] == nil) }
    }
    return rig.messages.first(where: isAcknowledgement)?["params"] ?? .null
  }

  static func isAcknowledgement(_ message: JSON) -> Bool {
    message["method"] == "notifications/subscriptions/acknowledged"
  }

  /// The first change to task `id` pushed on a listen stream that `matching`
  /// holds of, waiting for it without asking for the task.
  static func pushed(
    about id: String,
    on rig: ServedSessionRig,
    matching: @escaping (JSON) -> Bool,
  ) async -> JSON {
    await rig.output.until { _ in
      notices(about: id, in: rig).contains { matching($0["params"]) }
    }
    return notices(about: id, in: rig).first { matching($0["params"]) } ?? .null
  }

  static func notices(
    about id: String,
    in rig: ServedSessionRig,
  ) -> [JSON] {
    rig.messages.filter {
      $0["method"] == "notifications/tasks" && $0["params"]["taskId"] == .string(id)
    }
  }
}
