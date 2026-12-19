import CoworkContract
import CoworkFiles
import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("daemon.inheritance.an-adopted-workers-ending-reads-like-any-other")
struct AnAdoptedWorkersEndingReadsLikeAnyOtherTests {
  // @use-case:daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.a-success-has-no-reason-and-is-surveyed
  @Test func `an adopted worker that exits 0 succeeds with no reason and a surveyed containment`(
  ) async throws {
    let survey = MockContainmentSurvey(answering: .clean)

    let (ending, record) = try await adopt(exiting: .exited(status: 0), survey: survey)

    #expect(ending.state == .succeeded)
    #expect(ending.reason == nil)
    #expect(record.containment == .clean)
    #expect(survey.surveyed == [record.id])
    #expect(survey.groups.first??.leader == Self.pid)
  }

  // @use-case:end daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.a-success-has-no-reason-and-is-surveyed

  // @use-case:daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.a-judged-success-has-no-reason
  @Test func `a success judged from a whole kept step stream has no reason`() async throws {
    let store = MockHeldStorage()
    var record = try DaemonStage().leftRunning(1)
    record.outputRule = "stream_json_steps"
    record.verdictRule = "exit_code"
    record.launchFacts = LaunchFacts(
      backendFingerprint: "cw-fp-test",
      workers: "detached",
      backendSnapshot: BackendSnapshot(fields: [
        BackendField(name: "continuation_field", value: "sessionID"),
      ]),
    )
    try await store.create(record)
    try await store.append(Data(Self.steps.utf8), to: .stdout, of: record.id)

    let ending = try await AdoptedLaunch(
      record: record,
      pid: Self.pid,
      records: store,
      output: store,
      observing: ImmediateObservation(),
      surveying: MockContainmentSurvey(),
    ).settled()

    #expect(ending.state == .succeeded)
    #expect(ending.answer == "PONG", "\(ending)")
    #expect(ending.reason == nil)
  }

  // @use-case:end daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.a-judged-success-has-no-reason

  // @use-case:daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.a-failure-says-a-dotted-word
  @Test(arguments: [
    (Int32(3 << 8), Int32(3), "worker.exited_nonzero"),
    (Int32(9), Int32(9), "worker.signalled"),
  ])
  func `an adopted worker that fails says why in a dotted word`(
    status: Int32,
    exitStatus: Int32,
    word: String,
  ) async throws {
    let survey = MockContainmentSurvey(answering: .survivors(1))

    let (ending, record) = try await adopt(exiting: .exited(status: status), survey: survey)

    #expect(ending.state == .failed)
    #expect(ending.exitStatus == exitStatus)
    #expect(ending.reason == word)
    #expect(record.containment == .survivors(1))
  }

  // @use-case:end daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.a-failure-says-a-dotted-word

  // @use-case:daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.no-status-is-a-dotted-word-too
  @Test func `an exit the kernel gives no status for says so in a dotted word`() async throws {
    let (ending, _) = try await adopt(
      exiting: .exited(status: nil),
      survey: MockContainmentSurvey(),
    )

    #expect(ending.reason == "worker.status_unavailable")
  }

  // @use-case:end daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.no-status-is-a-dotted-word-too

  // @use-case:daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.an-unobserved-exit-is-never-surveyed
  @Test func `an exit that could not be observed runs no survey and reads unchecked`(
  ) async throws {
    let survey = MockContainmentSurvey(answering: .clean)

    let (_, record) = try await adopt(exiting: .abandoned, survey: survey)

    #expect(survey.surveyed.isEmpty)
    #expect(record.containment == .unchecked)
    #expect(record.ending?.reason == "worker.unobservable")
  }
  // @use-case:end daemon.inheritance.an-adopted-workers-ending-reads-like-any-other#unit-tests.an-unobserved-exit-is-never-surveyed
}

private extension AnAdoptedWorkersEndingReadsLikeAnyOtherTests {
  static let pid: Int32 = 999_998

  /// A whole captured one-step run in the step-stream grammar.
  static let steps = [
    #"{"type":"step_start","timestamp":1700000011780,"sessionID":"ses_000000000002BBBB"#
      + #"BBBBBBBBBB","part":{"id":"prt_000000000004DDDDDDDDDDDDDD","sessionID":"ses_00000"#
      + #"0000002BBBBBBBBBBBBBB","messageID":"msg_000000000001AAAAAAAAAAAAAA","type":"step"#
      + #"-start"}}"#,
    #"{"type":"text","timestamp":1700000012113,"sessionID":"ses_000000000002BBBBBBBBBB"#
      + #"BBBB","part":{"id":"prt_000000000005EEEEEEEEEEEEEE","sessionID":"ses_00000000000"#
      + #"2BBBBBBBBBBBBBB","messageID":"msg_000000000001AAAAAAAAAAAAAA","type":"text","tex"#
      + #"t":"PONG","time":{"start":1700000012107,"end":1700000012113}}}"#,
    #"{"type":"step_finish","timestamp":1700000012114,"sessionID":"ses_000000000002BBB"#
      + #"BBBBBBBBBBB","part":{"id":"prt_000000000006FFFFFFFFFFFFFF","sessionID":"ses_0000"#
      + #"00000002BBBBBBBBBBBBBB","messageID":"msg_000000000001AAAAAAAAAAAAAA","type":"ste"#
      + #"p-finish","reason":"stop","cost":0,"tokens":{"input":14894,"output":4,"reasoning"#
      + #"":17,"cache":{"read":0,"write":0}}}}"#,
  ].joined(separator: "\n") + "\n"

  func adopt(
    exiting ready: Ready,
    survey: MockContainmentSurvey,
  ) async throws -> (Ending, Record) {
    let store = MockHeldStorage()
    let record = try DaemonStage().leftRunning(1)
    try await store.create(record)
    let handle = AdoptedLaunch(
      record: record,
      pid: Self.pid,
      records: store,
      output: store,
      observing: ImmediateObservation(ready),
      surveying: survey,
    )
    let ending = try await handle.settled()
    return try (ending, #require(await store.read(record.id)))
  }
}
