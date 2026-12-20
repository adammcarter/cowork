import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport
@testable import CoworkBackends
@testable import CoworkDaemon

@Suite("backends.parity.a-cancel-never-waits-on-a-stalled-backend", .timeLimit(.minutes(1)))
struct ACancelNeverWaitsOnAStalledBackendTests {
  // @use-case:backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.the-cancel-tool-answers-when-the-backend-never-does
  @Test func `the cancel tool answers when the backend never does`() async throws {
    let stalled = try await Self.stalled()
    let (rig, endpoint, running, session) =
      (stalled.rig, stalled.endpoint, stalled.running, stalled.session)

    let cancelling = Task {
      try await Self.asking(.cancelCorrelated(request: "c1", id: DaemonStage.id(1)), on: session)
    }
    // Only the launchers' own dial is turned: the station never answers.
    await endpoint.clock.advance(by: ProviderLaunch.lateAnswerGrace, onceParked: 1)
    let answered = try await cancelling.value
    await rig.stop(running)

    guard case let .status(record) = answered else {
      Issue.record("the cancelled record is answered: \(answered)")
      return
    }
    #expect(record.ending?.state == .cancelled)
    let completed = try #require(await rig.stage.records.read(DaemonStage.id(1))?.completion)
    #expect(completed.notes.contains("endpoint.remote_outcome=unknown"))
    #expect(!completed.notes.contains("endpoint.late_response_retained"))
  }

  // @use-case:end backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.the-cancel-tool-answers-when-the-backend-never-does

  // @use-case:backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.a-stop-departs-when-the-backend-never-answers
  @Test func `a stop departs when the backend never answers`() async throws {
    let stalled = try await Self.stalled()
    let (rig, endpoint, running) = (stalled.rig, stalled.endpoint, stalled.running)

    await rig.signals.deliverStop()
    await endpoint.clock.advance(by: ProviderLaunch.lateAnswerGrace, onceParked: 1)

    #expect(await running.value == .stopped)
    let record = try #require(await rig.stage.records.read(DaemonStage.id(1)))
    #expect(record.ending?.state == .cancelled)
    #expect(record.completion != nil, "the stalled dispatch is settled, not orphaned")
  }

  // @use-case:end backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.a-stop-departs-when-the-backend-never-answers

  // @use-case:backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.a-cancelled-daemon-departs-when-the-backend-never-answers
  @Test func `a cancelled daemon departs when the backend never answers`() async throws {
    let stalled = try await Self.stalled()
    let (rig, running) = (stalled.rig, stalled.running)

    // The drain runs apart from the cancelled task, so it gives the late
    // answer its grace like any stop does, and no longer.
    running.cancel()
    await stalled.endpoint.clock.advance(by: ProviderLaunch.lateAnswerGrace, onceParked: 1)

    #expect(await running.value == .stopped)
    let record = try #require(await rig.stage.records.read(DaemonStage.id(1)))
    #expect(record.ending?.state == .cancelled)
    #expect(record.completion != nil, "the stalled dispatch is settled, not orphaned")
  }

  // @use-case:end backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.a-cancelled-daemon-departs-when-the-backend-never-answers

  // @use-case:backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.a-cancel-whose-caller-goes-away-still-tears-the-receive-down
  @Test func `a cancel whose caller goes away still tears the receive down`() async throws {
    let records = MemoryRecordStore()
    let endpoint = MockEndpointLaunchers(
      records: records,
      output: MemoryOutputStore(records: records),
    )
    let launcher = await endpoint.launcher(
      for: BackendFixtures.provider(),
      credentials: EnvironmentCredentials([:]),
    )
    let handle = try await launcher.launch(MockEndpointLaunchers.request(1), as: "p")
    await endpoint.station.parked(atLeast: 1)

    // No clock is turned: the caller leaving is what ends the grace.
    let cancelling = Task { await handle.cancel() }
    cancelling.cancel()
    await cancelling.value

    #expect(try await handle.settled().state == .cancelled)
    let completed = try #require(await records.read(DaemonStage.id(1))?.completion)
    #expect(completed.notes.contains("endpoint.remote_outcome=unknown"))
  }

  // @use-case:end backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.a-cancel-whose-caller-goes-away-still-tears-the-receive-down

  // @use-case:backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.an-answer-landing-within-the-grace-is-kept-beneath-the-cancellation
  @Test func `an answer landing within the grace is kept beneath the cancellation`() async throws {
    let stalled = try await Self.stalled()
    let (rig, endpoint, running, session) =
      (stalled.rig, stalled.endpoint, stalled.running, stalled.session)

    let cancelling = Task {
      try await Self.asking(.cancelCorrelated(request: "c1", id: DaemonStage.id(1)), on: session)
    }
    // All but the last second of the grace goes by, then the answer lands.
    await endpoint.clock.parked(atLeast: 1)
    endpoint.clock.advance(by: ProviderLaunch.lateAnswerGrace - .seconds(1))
    endpoint.station.advance(by: MockEndpointLaunchers.answerAfter)
    let answered = try await cancelling.value
    let stdout = await rig.stage.output.read(.stdout, of: DaemonStage.id(1)).bytes
    await rig.stop(running)

    guard case let .status(record) = answered else {
      Issue.record("the cancelled record is answered: \(answered)")
      return
    }
    #expect(record.ending?.state == .cancelled)
    #expect(String(decoding: stdout, as: UTF8.self) == "answer")
    let completed = try #require(await rig.stage.records.read(DaemonStage.id(1))?.completion)
    #expect(completed.notes.contains("endpoint.late_response_retained"))
  }

  // @use-case:end backends.parity.a-cancel-never-waits-on-a-stalled-backend#unit-tests.an-answer-landing-within-the-grace-is-kept-beneath-the-cancellation
}

private extension ACancelNeverWaitsOnAStalledBackendTests {
  /// A daemon serving one session whose one endpoint dispatch has reached a
  /// station that will never answer.
  /// What a stalled dispatch's test is handed.
  struct Stalled {
    let rig: DaemonRig
    let endpoint: MockEndpointLaunchers
    let running: Task<Departure, Never>
    let session: MemorySession
  }

  static func stalled() async throws -> Stalled {
    let stage = try DaemonStage(afterwards: .loads(BackendFixtures.provider()))
    let endpoint = MockEndpointLaunchers(records: stage.records, output: stage.output)
    let rig = DaemonRig(stage: stage, launchers: endpoint)
    let (running, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    let started = try await asking(
      .startCorrelated(request: "s1", launch: MockEndpointLaunchers.request(1), row: "p"),
      on: session,
    )
    guard case .started = started else {
      Issue.record("the endpoint dispatch starts: \(started)")
      throw CancellationError()
    }
    await endpoint.station.parked(atLeast: 1)
    await rig.daemon.attachments.launchComplete(DaemonStage.id(1))
    return Stalled(rig: rig, endpoint: endpoint, running: running, session: session)
  }

  static func asking(_ ask: SessionAsk, on session: MemorySession) async throws -> RegistryResult {
    let request = try #require(RegistryInput.request(ask))
    await session.ask(ask)
    return try #require(await session.answer(for: request)).result
  }
}
