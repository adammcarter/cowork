import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.only-tasks-cancel-stops-a-launch", .timeLimit(.minutes(1)))
struct OnlyTasksCancelStopsALaunchTests {
  // @use-case:tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.cancel-stops-the-worker
  @Test
  func `tasks cancel stops the worker and the task reads cancelled`() async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)
    let id = try await Self.launched(rig, daemon)

    let cancelled = await rig.request("tasks/cancel", params: ["taskId": .string(id)])
    let read = await rig.request("tasks/get", params: ["taskId": .string(id)])

    #expect(cancelled["error"] == .null)
    #expect(await daemon.count("stopTask") == 1)
    #expect(await daemon.record.ending?.state == .cancelled)
    #expect(await daemon.notes[id]?.progress == .cancelled)
    #expect(read["result"]["status"] == "cancelled")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.cancel-stops-the-worker

  // @use-case:tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.refused-cancel-keeps-working
  @Test
  func `a cancel the daemon refuses leaves the task working`() async throws {
    let daemon = MockTaskDaemon()
    await daemon.refuseCancel()
    let rig = Self.session(daemon)
    let id = try await Self.launched(rig, daemon)

    let cancelled = await rig.request("tasks/cancel", params: ["taskId": .string(id)])
    let read = await rig.request("tasks/get", params: ["taskId": .string(id)])

    #expect(cancelled["error"]["message"].string?.contains("cancel.not_live") == true)
    #expect(await daemon.notes[id]?.progress == .working)
    #expect(read["result"]["status"] == "working")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.refused-cancel-keeps-working

  // @use-case:tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.note-settled-first
  @Test
  func `a note the daemon settles first still leaves the cancel answered and the worker stopped`(
  ) async throws {
    let daemon = MockTaskDaemon()
    await daemon.settleOnCancel()
    let rig = Self.session(daemon)
    let id = try await Self.launched(rig, daemon)

    let cancelled = await rig.request("tasks/cancel", params: ["taskId": .string(id)])
    let read = await rig.request("tasks/get", params: ["taskId": .string(id)])
    let other = Self.session(daemon)
    let elsewhere = await other.request("tasks/get", params: ["taskId": .string(id)])

    #expect(cancelled["error"] == .null)
    #expect(await daemon.count("endTask") == 1)
    #expect(await daemon.record.ending?.state == .cancelled)
    #expect(read["result"]["status"] == "cancelled")
    #expect(elsewhere["result"]["status"] == "cancelled")
    #expect(elsewhere["result"]["result"] == .null)
    #expect(elsewhere["result"]["statusMessage"].string?.contains(#""state":"cancelled""#) == true)
    await rig.close()
    await other.close()
  }

  // @use-case:end tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.note-settled-first

  // @use-case:tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.cancel-from-another-process
  @Test
  func `a task this process never saw is cancelled through its note`() async throws {
    let daemon = MockTaskDaemon()
    let first = Self.session(daemon)
    let id = try await Self.launched(first, daemon)
    await first.close()
    let second = Self.session(daemon)

    let cancelled = await second.request("tasks/cancel", params: ["taskId": .string(id)])
    let read = await second.request("tasks/get", params: ["taskId": .string(id)])

    #expect(cancelled["error"] == .null)
    #expect(await daemon.record.ending?.state == .cancelled)
    #expect(read["result"]["status"] == "cancelled")
    await second.close()
  }

  // @use-case:end tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.cancel-from-another-process

  // @use-case:tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.holding-the-task-is-enough
  @Test
  func `a session that does not own the dispatch stops it by its task, and only by its task`(
  ) async throws {
    let daemon = MockTaskDaemon()
    let first = Self.session(daemon)
    let id = try await Self.launched(first, daemon)
    await first.close()
    await daemon.disown()
    let reconnected = Self.session(daemon)

    let byDispatch = await reconnected.call(
      "dispatch_cancel",
      arguments: ["id": .string(MockTaskDaemon.dispatch.value)],
    )
    let stillRunning = await daemon.record.ending == nil
    let cancelled = await reconnected.request("tasks/cancel", params: ["taskId": .string(id)])
    let read = await reconnected.request("tasks/get", params: ["taskId": .string(id)])

    #expect(byDispatch["result"]["isError"] == true, "dispatch_cancel keeps its ownership check")
    #expect(stillRunning)
    #expect(cancelled["error"] == .null)
    #expect(await daemon.record.ending?.state == .cancelled)
    #expect(read["result"]["status"] == "cancelled")
    await reconnected.close()
  }
  // @use-case:end tools.sdk-session.only-tasks-cancel-stops-a-launch#unit-tests.holding-the-task-is-enough
}

private extension OnlyTasksCancelStopsALaunchTests {
  static let launch: JSON = [
    "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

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

  /// Launches one dispatch and waits until its task is noted.
  static func launched(_ rig: ServedSessionRig, _ daemon: MockTaskDaemon) async throws -> String {
    let created = await rig.call("dispatch_start", arguments: launch)
    let id = try #require(created["result"]["taskId"].string)
    await daemon.asked("readTask", times: 1)
    return id
  }
}
