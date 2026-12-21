import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The survey behind every CLI ending: scan, identity-check, signal, rescan
/// fresh, verdict — and `clean` only when that search actually ran and found
/// nothing.
@Suite(
  "workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned",
  .timeLimit(.minutes(1)),
)
struct EveryCLIEndingIsSurveyedAndCleanIsEarnedTests {
  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-world-holding-nothing-of-this-dispatch-earns-clean-from-one-fresh-scan
  @Test func `a world holding nothing of this dispatch earns clean from one fresh scan`(
  ) async {
    let world = MockStagedProcesses([
      MockStagedProcesses.Staged(pid: 900, group: 900),
    ])
    #expect(await Self.survey(world) == .clean)
    #expect(world.scans == 1, "clean is earned from a scan that ran")
    #expect(world.signalled.isEmpty, "a stranger is never signalled")
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-world-holding-nothing-of-this-dispatch-earns-clean-from-one-fresh-scan

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-helper-that-left-the-group-is-found-by-its-mark-killed-and-clean-is-earned
  @Test func `a helper that left the group is found by its mark, killed, and clean is earned`(
  ) async {
    let world = MockStagedProcesses([
      MockStagedProcesses.Staged(pid: 4242, group: 4242, mark: .marked(Self.id)),
    ])
    #expect(await Self.survey(world) == .clean)
    #expect(world.signalled == [4242])
    #expect(world.scans >= 2, "the clean is justified by a FRESH rescan, not the first list")
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-helper-that-left-the-group-is-found-by-its-mark-killed-and-clean-is-earned

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-descendant-still-in-the-group-is-found-without-any-mark-at-all
  @Test func `a descendant still in the group is found without any mark at all`() async {
    let world = MockStagedProcesses([
      MockStagedProcesses.Staged(pid: 51, group: Self.leader, mark: .unreadable),
    ])
    #expect(await Self.survey(world) == .clean)
    #expect(world.signalled == [51])
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-descendant-still-in-the-group-is-found-without-any-mark-at-all

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-survivor-the-kill-cannot-remove-is-counted-and-never-cleared
  @Test func `a survivor the kill cannot remove is counted, and never cleared`() async {
    let world = MockStagedProcesses([
      MockStagedProcesses.Staged(pid: 51, group: Self.leader, killable: false),
    ])
    #expect(await Self.survey(world) == .survivors(1))
    #expect(world.signalled == [51], "signalled once; re-signalling a SIGKILL buys nothing")
    #expect(world.scans == ContainmentSurvey.rescans + 1, "the retry is bounded, not a vigil")
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-survivor-the-kill-cannot-remove-is-counted-and-never-cleared

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-scan-the-kernel-refuses-is-a-fault-never-a-clean-nobody-earned
  @Test func `a scan the kernel refuses is a fault, never a clean nobody earned`() async {
    let world = MockStagedProcesses(refuseScan: true)
    #expect(await Self.survey(world) == .fault)
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-scan-the-kernel-refuses-is-a-fault-never-a-clean-nobody-earned

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-process-outside-every-mechanism-is-neither-counted-nor-signalled
  @Test func `a process outside every mechanism is neither counted nor signalled`() async {
    for mark in [DispatchMark.marked(Self.other), .unreadable, .unmarked] {
      let world = MockStagedProcesses([
        MockStagedProcesses.Staged(pid: 700, group: 700, mark: mark),
      ])
      #expect(await Self.survey(world) == .clean, "\(mark)")
      #expect(world.signalled.isEmpty, "suspicion is not identification: \(mark)")
    }
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-process-outside-every-mechanism-is-neither-counted-nor-signalled

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-recycled-group-number-takes-the-group-s-authority-away
  @Test func `a recycled group number takes the group's authority away`() async {
    // Something else was given the leader's pid after it was reaped, so every
    // process wearing that pgid is a stranger.
    let world = MockStagedProcesses([
      MockStagedProcesses.Staged(
        pid: Self.leader,
        group: Self.leader,
        started: ProcessStartTime(seconds: 999, microseconds: 9),
      ),
      MockStagedProcesses.Staged(pid: 51, group: Self.leader),
    ])
    #expect(await Self.survey(world) == .clean)
    #expect(world.signalled.isEmpty, "a recycled number is never killed on the strength of it")
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-recycled-group-number-takes-the-group-s-authority-away

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-group-nobody-proved-is-no-authority-at-all
  @Test func `a group nobody proved is no authority at all`() async {
    let world = MockStagedProcesses([
      MockStagedProcesses.Staged(pid: 51, group: Self.leader),
    ])
    let verdict = await ContainmentSurvey(discovery: world).survey(Self.id, group: nil)
    #expect(verdict == .clean)
    #expect(world.signalled.isEmpty)
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-group-nobody-proved-is-no-authority-at-all

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.an-un-reaped-corpse-is-not-a-survivor
  @Test func `an un-reaped corpse is not a survivor`() async {
    let world = MockStagedProcesses([
      MockStagedProcesses.Staged(pid: Self.leader, group: Self.leader, corpse: true),
    ])
    #expect(await Self.survey(world) == .clean)
    #expect(world.signalled.isEmpty, "a corpse is nobody's survivor")
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.an-un-reaped-corpse-is-not-a-survivor

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.the-surveying-process-is-never-signalled-or-counted
  @Test(arguments: ["marked", "in the group"])
  func `the surveying process is never signalled or counted, and the rest still is`(
    standing: String,
  ) async {
    let own = getpid()
    let world = MockStagedProcesses([
      standing == "marked"
        ? MockStagedProcesses.Staged(pid: own, group: own, mark: .marked(Self.id))
        : MockStagedProcesses.Staged(pid: own, group: Self.leader),
      MockStagedProcesses.Staged(pid: 51, group: Self.leader),
    ])
    #expect(await Self.survey(world) == .clean)
    #expect(world.signalled == [51], "a survey must never end the process running it")
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.the-surveying-process-is-never-signalled-or-counted

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.an-exit-reaches-the-survey-and-the-verdict-lands-on-the-record
  @Test(arguments: [
    Containment.clean,
    Containment.survivors(2),
    Containment.fault,
  ])
  func `an exit reaches the survey and the verdict lands on the record`(
    verdict: Containment,
  ) async throws {
    let stage = LaunchStage(script: .init(ending: .exited(0), containment: verdict))
    _ = try await stage.launch().settled()
    #expect(await stage.records.read(stage.id)?.completion?.containment == verdict)
    #expect(await stage.spawner.handles.first?.surveyCount == 1, "one ending owes one survey")
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.an-exit-reaches-the-survey-and-the-verdict-lands-on-the-record

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-failing-exit-reaches-the-survey-too
  @Test func `a failing exit reaches the survey too`() async throws {
    let stage = LaunchStage(script: .init(ending: .exited(7), containment: .survivors(1)))
    let ending = try await stage.launch().settled()
    #expect(ending.state == .failed)
    #expect(await stage.records.read(stage.id)?.completion?.containment == .survivors(1))
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-failing-exit-reaches-the-survey-too

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-cancel-reaches-the-survey
  @Test func `a cancel reaches the survey`() async throws {
    let stage = LaunchStage(script: .init(lingers: .seconds(60), containment: .survivors(3)))
    let handle = try await stage.launch()
    await handle.cancel()
    let ending = try await handle.settled()
    #expect(ending.state == .cancelled)
    #expect(await stage.records.read(stage.id)?.completion?.containment == .survivors(3))
    #expect(await stage.spawner.handles.first?.surveyCount == 1)
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-cancel-reaches-the-survey

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-timeout-reaches-the-survey
  @Test func `a timeout reaches the survey`() async throws {
    var row = LaunchStage.minimalRow()
    row.timeoutSeconds = 1
    let clock = ManualClock()
    let stage = LaunchStage(
      row: row,
      script: .init(lingers: .seconds(60), containment: .fault),
      clock: clock,
    )
    let handle = try await stage.launch()
    await clock.advance(by: .seconds(1), onceParked: 2)
    let ending = try await handle.settled()
    #expect(ending.state == .timedOut)
    #expect(await stage.records.read(stage.id)?.completion?.containment == .fault)
  }

  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-timeout-reaches-the-survey

  // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-handle-that-never-started-a-process-group-says-unchecked
  @Test func `a handle that never started a process group says unchecked`() async {
    #expect(await Bare().contained(for: Self.id) == .unchecked)
  }
  // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#unit-tests.a-handle-that-never-started-a-process-group-says-unchecked
}

private extension EveryCLIEndingIsSurveyedAndCleanIsEarnedTests {
  /// A handle with no real process group behind it, taking the protocol's own
  /// answer rather than supplying one.
  struct Bare: ProcessHandle {
    let pid: Int32 = 1
    let events = AsyncStream<ProcessEvent> { $0.finish() }
    func stop(gracePeriod _: Duration) async {}
  }

  static let leader: Int32 = 50
  static var id: DispatchID {
    var generator = SeededGenerator(seed: 1)
    return DispatchID(minting: &generator, at: 1)
  }

  static var other: DispatchID {
    var generator = SeededGenerator(seed: 2)
    return DispatchID(minting: &generator, at: 2)
  }

  static func survey(_ world: MockStagedProcesses) async -> Containment {
    await ContainmentSurvey(discovery: world).survey(
      id,
      group: ProcessGroup(
        leader: leader,
        started: ProcessStartTime(seconds: 100, microseconds: 1),
      ),
    )
  }
}
