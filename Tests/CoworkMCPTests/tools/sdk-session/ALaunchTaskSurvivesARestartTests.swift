import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.a-launch-task-survives-a-restart", .timeLimit(.minutes(1)))
struct ALaunchTaskSurvivesARestartTests {
  // @use-case:tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.read-from-the-note
  @Test
  func `a session that never saw the task answers it from its note`() async throws {
    let daemon = MockTaskDaemon()
    try await daemon.keep(Self.note())
    let rig = Self.session(daemon)

    let working = await rig.request("tasks/get", params: ["taskId": .string(Self.taskID)])
    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    let ended = await rig.request("tasks/get", params: ["taskId": .string(Self.taskID)])

    #expect(working["result"]["status"] == "working")
    #expect(working["result"]["pollIntervalMs"] == 10000)
    #expect(working["result"]["ttlMs"] == .null)
    #expect(ended["result"]["status"] == "completed")
    #expect(ended["result"]["result"]["structuredContent"]["wait"]["reason"] == "ended")
    #expect(ended["result"]["result"]["structuredContent"]["next"] == .null)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.read-from-the-note

  // @use-case:tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.a-cancelled-worker-reads-cancelled-from-the-note
  // @use-case:tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#unit-tests.a-cancelled-worker-reads-cancelled-from-the-note
  @Test
  func `a session that never saw the task reads a cancelled worker's task as cancelled`(
  ) async throws {
    let daemon = MockTaskDaemon()
    try await daemon.keep(Self.note())
    await daemon.reckon(.ended(Ending(
      state: .cancelled,
      at: Date(timeIntervalSince1970: 3000),
      answer: "stopped",
    )))
    let rig = Self.session(daemon)

    let ended = await rig.request("tasks/get", params: ["taskId": .string(Self.taskID)])

    #expect(ended["result"]["status"] == "cancelled")
    #expect(ended["result"]["result"] == .null)
    let message = try #require(ended["result"]["statusMessage"].string)
    #expect(message.hasPrefix(#"{"answer":"stopped","#))
    #expect(message.hasSuffix(
      "\nTranscript: cowork://dispatch/" + MockTaskDaemon.dispatch.value + "/stdout",
    ))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#unit-tests.a-cancelled-worker-reads-cancelled-from-the-note
  // @use-case:end tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.a-cancelled-worker-reads-cancelled-from-the-note

  // @use-case:tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.refused-note-ends-the-task
  @Test
  func `a task the daemon has no note of reads completed as an error`() async {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let read = await rig.request("tasks/get", params: ["taskId": .string(Self.taskID)])

    #expect(read["result"]["status"] == "completed")
    #expect(read["result"]["result"]["isError"] == true)
    #expect(read["result"]["result"]["content"][0]["text"] == "refused: task.unknown")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.refused-note-ends-the-task

  // @use-case:tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.daemon-lost
  @Test
  func `a daemon lost while watching completes the task as an error and stops nothing`(
  ) async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: clock)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(created["result"]["taskId"].string)
    await daemon.asked("readTask", times: 1)
    await daemon.leave()
    _ = await rig.settled(task: id, clock: clock, daemon: daemon)
    let read = await rig.request("tasks/get", params: ["taskId": .string(id)])

    #expect(read["result"]["status"] == "completed")
    #expect(read["result"]["result"]["isError"] == true)
    #expect(await daemon.count("cancelCorrelated") == 0)
    #expect(await daemon.count("endTask") == 0)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.daemon-lost

  // @use-case:tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.session-end-stops-nothing
  @Test
  func `a session that ends while a task watches stops nothing`() async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    _ = try #require(created["result"]["taskId"].string)
    await daemon.asked("readTask", times: 1)
    await rig.close()

    #expect(await daemon.count("cancelCorrelated") == 0)
    #expect(await daemon.count("endTask") == 0)
  }

  // @use-case:end tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.session-end-stops-nothing

  // @use-case:tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.one-watcher-leaving-leaves-the-task
  @Test
  func `one watcher leaving leaves the task to every other holder`() async throws {
    let daemon = MockTaskDaemon()
    let leaving = Self.session(daemon)
    let staying = Self.session(daemon)

    let created = await leaving.call("dispatch_start", arguments: Self.launch)
    let id = try #require(created["result"]["taskId"].string)
    await daemon.asked("readTask", times: 1)
    await leaving.close()
    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    let read = await staying.request("tasks/get", params: ["taskId": .string(id)])

    #expect(read["result"]["status"] == "completed")
    #expect(read["result"]["result"]["structuredContent"]["wait"]["reason"] == "ended")
    #expect(await daemon.count("cancelCorrelated") == 0)
    #expect(await daemon.count("endTask") == 0)
    #expect(await daemon.count("stopTask") == 0)
    await staying.close()
  }

  // @use-case:end tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.one-watcher-leaving-leaves-the-task

  // @use-case:tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.broken-wire-is-no-cancel
  @Test
  func `a send that fails is a broken wire, never a cancellation`() async throws {
    let channel = MemoryChannel()
    let client = daemonClient(over: channel)
    let opening = Task { try await client.attach(ToolsRig.hello) }
    #expect(await channel.until { $0.lines.count == 1 })
    try channel.arrive(WireCoder().encode(Greeting.serving(notes: [], resuming: [])) + [10])
    _ = try await opening.value
    channel.fail(with: .theFarEndHasGone)

    await #expect(throws: WireFault.theFarEndHasGone) {
      try await client.call(.status(request: "lost", id: ToolsRig.id))
    }
    await client.close()
  }
  // @use-case:end tools.sdk-session.a-launch-task-survives-a-restart#unit-tests.broken-wire-is-no-cancel
}

private extension ALaunchTaskSurvivesARestartTests {
  static let taskID = "c2Vzc2lvbi10YXNrLW9uZQ"
  static let launch: JSON = [
    "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

  static func note() throws -> TaskNote {
    try TaskNote(
      task: #require(TaskID(taskID)),
      dispatch: MockTaskDaemon.dispatch,
      watch: .launch,
      session: ToolsRig.hello.origin.session,
      createdAt: Date(timeIntervalSince1970: 1000),
    )
  }

  static func session(
    _ daemon: MockTaskDaemon,
    clock: ManualClock = ManualClock(),
  ) -> ServedSessionRig {
    let session = ToolsRig.hello.origin.session
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock),
      declaringTasks: true,
      clock: clock,
    )
  }
}
