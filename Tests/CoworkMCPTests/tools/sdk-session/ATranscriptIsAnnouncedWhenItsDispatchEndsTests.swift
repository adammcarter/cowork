import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends",
  .timeLimit(.minutes(1)),
)
struct ATranscriptIsAnnouncedWhenItsDispatchEndsTests {
  // @use-case:tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#unit-tests.advertised-and-honoured
  @Test
  func `resources are advertised with subscriptions, and a listen naming transcripts honours them`(
  ) async {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: ManualClock())

    let discovered = await rig.request("server/discover")
    let acknowledged = await Self.listen(on: rig, naming: Self.transcripts)

    #expect(discovered["result"]["capabilities"]["resources"]["subscribe"] == true)
    #expect(acknowledged["notifications"]["resourceSubscriptions"] == .array(Self.transcripts))
    #expect(acknowledged["notifications"]["resourcesListChanged"] == true)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#unit-tests.advertised-and-honoured

  // @use-case:tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#unit-tests.an-ended-dispatch-is-announced
  @Test(arguments: [DispatchState.succeeded, .failed, .cancelled, .needsInput])
  func `a watched dispatch that ends announces each transcript once, before its task ends`(
    state: DispatchState,
  ) async throws {
    let daemon = MockTaskDaemon()
    let clock = ManualClock()
    let rig = Self.session(daemon, clock: clock)
    let task = try await Self.start(on: rig)
    _ = await Self.listen(on: rig, naming: Self.transcripts, task: task)

    await daemon.reckon(.ended(Ending(state: state, at: Date(timeIntervalSince1970: 3000))))
    await Self.ending(of: task, on: rig, clock: clock, daemon: daemon)

    #expect(Self.updates(in: rig).allSatisfy { Self.isOnStream($0) })
    let updates = Self.updates(in: rig)
    #expect(updates.count == 2)
    #expect(Set(updates.compactMap { $0["params"]["uri"].string })
      == Set(Self.transcripts.compactMap(\.string)))
    #expect(updates.allSatisfy { $0["params"]["_meta"][Self.subscriptionID] == Self.stream })
    #expect(Self.listChanges(in: rig).count == 1, "the ended dispatch's listing changed")
    let ended = try #require(Self.position(in: rig) { Self.isTaskEnded($0, task: task) })
    let announced = try #require(Self
      .lastPosition(in: rig) { Self.isUpdate($0) || Self.isListChange($0) })
    #expect(announced < ended, "the notices go out on the stream before the task's ending")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#unit-tests.an-ended-dispatch-is-announced

  // @use-case:tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#unit-tests.nothing-ended-nothing-announced
  @Test(arguments: [
    nil,
    TaskResult.askedItsCaller(number: 1, text: "Which way?"),
    .awaitingInput(turn: 1),
  ])
  func `a worker that runs, asks or waits for a reply announces no transcript`(
    result: TaskResult?,
  ) async throws {
    let daemon = MockTaskDaemon()
    let clock = ManualClock()
    let rig = Self.session(daemon, clock: clock)
    let task = try await Self.start(on: rig)
    _ = await Self.listen(on: rig, naming: Self.transcripts, task: task)

    if let result {
      await daemon.reckon(result)
      await Self.ending(of: task, on: rig, clock: clock, daemon: daemon)
      #expect(Self.position(in: rig) { Self.isTaskEnded($0, task: task) } != nil)
    } else {
      await daemon.asked("readTask", times: 1)
      await clock.advance(by: .seconds(2), onceParked: 2)
      await daemon.asked("readTask", times: 2)
      #expect(await daemon.notes[task]?.progress.isTerminal == false)
    }

    #expect(Self.updates(in: rig).isEmpty)
    #expect(Self.listChanges(in: rig).isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#unit-tests.nothing-ended-nothing-announced

  // @use-case:tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#unit-tests.an-unwatched-transcript-is-not-announced
  @Test
  func `a stream naming only another dispatch's transcript hears nothing when this one ends`(
  ) async throws {
    let daemon = MockTaskDaemon()
    let clock = ManualClock()
    let rig = Self.session(daemon, clock: clock)
    let task = try await Self.start(on: rig)
    let elsewhere = JSON.string("cowork://dispatch/" + MockTaskDaemon.followUp.value + "/stdout")
    let acknowledged = await Self.listen(on: rig, naming: [elsewhere], task: task)

    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    await Self.ending(of: task, on: rig, clock: clock, daemon: daemon)

    #expect(acknowledged["notifications"]["resourceSubscriptions"] == [elsewhere])
    #expect(Self.position(in: rig) { Self.isTaskEnded($0, task: task) } != nil)
    #expect(Self.updates(in: rig).isEmpty)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#unit-tests.an-unwatched-transcript-is-not-announced
}

private extension ATranscriptIsAnnouncedWhenItsDispatchEndsTests {
  static let stream: JSON = "listen-transcripts"
  static let subscriptionID = "io.modelcontextprotocol/subscriptionId"

  static let launch: JSON = [
    "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

  /// The two transcript addresses of the dispatch the session starts.
  static var transcripts: [JSON] {
    ["stdout", "stderr"]
      .map { .string("cowork://dispatch/" + MockTaskDaemon.dispatch.value + "/" + $0) }
  }

  /// A session serving the read and write tools, for a client that runs tasks.
  static func session(_ daemon: MockTaskDaemon, clock: ManualClock) -> ServedSessionRig {
    let session = ToolsRig.hello.origin.session
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock),
      declaringTasks: true,
      clock: clock,
    )
  }

  /// Starts the dispatch as a task and returns the task's id.
  static func start(on rig: ServedSessionRig) async throws -> String {
    let created = await rig.call("dispatch_start", arguments: launch)
    return try #require(created["result"]["taskId"].string)
  }

  /// Opens this test's listen stream for `uris` and resource list changes,
  /// and for `task`'s changes when one is named, and returns what its
  /// acknowledgement honours. One stream writes its events in the order they
  /// were published, so a task change on it shows what came before.
  static func listen(
    on rig: ServedSessionRig,
    naming uris: [JSON],
    task: String? = nil,
  ) async -> JSON {
    var notifications: JSON = ["resourceSubscriptions": .array(uris), "resourcesListChanged": true]
    if let task {
      notifications = [
        "resourceSubscriptions": .array(uris),
        "resourcesListChanged": true,
        "taskIds": [.string(task)],
      ]
    }
    rig.send("subscriptions/listen", id: stream, params: ["notifications": notifications])
    await rig.output.until { _ in
      rig.messages.contains { isAcknowledgement($0) || ($0["id"] == stream && $0["method"] == nil) }
    }
    return rig.messages.first(where: isAcknowledgement)?["params"] ?? .null
  }

  /// Returns once this test's stream says task `task` no longer works. The
  /// watch reads the note, then sleeps a lap on `clock`: when the read it
  /// last made did not settle the note, the clock is turned one lap once the
  /// watch and the diagnostics beside it are parked. Nothing here is timed.
  static func ending(
    of task: String,
    on rig: ServedSessionRig,
    clock: ManualClock,
    daemon: MockTaskDaemon,
  ) async {
    await daemon.asked("readTask", times: 1)
    if await daemon.notes[task]?.progress.isTerminal != true {
      let reads = await daemon.count("readTask")
      await clock.advance(by: .seconds(2), onceParked: 2)
      await daemon.asked("readTask", times: reads + 1)
    }
    await rig.output.until { _ in rig.messages.contains { isTaskEnded($0, task: task) } }
  }

  static func isAcknowledgement(_ message: JSON) -> Bool {
    message["method"] == "notifications/subscriptions/acknowledged"
      && message["params"]["_meta"][subscriptionID] == stream
  }

  static func isOnStream(_ message: JSON) -> Bool {
    message["params"]["_meta"][subscriptionID] == stream
  }

  static func isUpdate(_ message: JSON) -> Bool {
    message["method"] == "notifications/resources/updated"
  }

  static func isListChange(_ message: JSON) -> Bool {
    message["method"] == "notifications/resources/list_changed"
  }

  /// A change written on this test's stream saying task `task` no longer
  /// works.
  static func isTaskEnded(_ message: JSON, task: String) -> Bool {
    message["method"] == "notifications/tasks" && message["params"]["taskId"] == .string(task)
      && message["params"]["_meta"][subscriptionID] == stream
      && message["params"]["status"].string.map { $0 != "working" } == true
  }

  static func updates(in rig: ServedSessionRig) -> [JSON] {
    rig.messages.filter(isUpdate)
  }

  static func listChanges(in rig: ServedSessionRig) -> [JSON] {
    rig.messages.filter(isListChange)
  }

  static func position(in rig: ServedSessionRig, of matching: (JSON) -> Bool) -> Int? {
    rig.messages.firstIndex(where: matching)
  }

  static func lastPosition(in rig: ServedSessionRig, of matching: (JSON) -> Bool) -> Int? {
    rig.messages.lastIndex(where: matching)
  }
}
