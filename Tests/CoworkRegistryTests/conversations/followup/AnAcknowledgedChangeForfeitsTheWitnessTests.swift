import CoworkConfig
import CoworkContract
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.an-acknowledged-change-forfeits-the-witness")
struct AnAcknowledgedChangeForfeitsTheWitnessTests {
  // @use-case:conversations.followup.an-acknowledged-change-forfeits-the-witness#unit-tests.handle-equality-is-still-refused-after-an-acknowledgement
  @Test func `handle equality is still refused after an acknowledgement`() async throws {
    let laundered = try await Self.acknowledgedChild()
    #expect(laundered.child.launchFacts?.continuationWitness == .forfeited)
    #expect(laundered.child.continuationVerdict == .forfeited)
    #expect(laundered.child.continuation == laundered.child.launchFacts?.continuationAttempt?
      .handleSent)
  }

  // @use-case:end conversations.followup.an-acknowledged-change-forfeits-the-witness#unit-tests.handle-equality-is-still-refused-after-an-acknowledgement

  // @use-case:conversations.followup.an-acknowledged-change-forfeits-the-witness#unit-tests.the-approved-change-is-on-the-record-whole
  @Test func `the approved change is on the record whole`() async throws {
    let laundered = try await Self.acknowledgedChild()
    let acknowledged = try #require(laundered.child.launchFacts?.continuationAttempt?.acknowledged)
    #expect(acknowledged == laundered.transition)
    #expect(acknowledged.predecessor == laundered.predecessor)
  }

  // @use-case:end conversations.followup.an-acknowledged-change-forfeits-the-witness#unit-tests.the-approved-change-is-on-the-record-whole

  // @use-case:conversations.followup.an-acknowledged-change-forfeits-the-witness#unit-tests.every-descendant-inherits-the-forfeit
  @Test func `every descendant inherits the forfeit`() async throws {
    let laundered = try await Self.acknowledgedChild()
    var grandchild = try await Self.followUp(
      laundered.stage,
      from: laundered.child,
      configuration: laundered.current,
      seed: 4,
    )
    #expect(grandchild.launchFacts?.continuationWitness == .forfeited)
    grandchild.continuation = "h_echoed_2b8"
    #expect(grandchild.continuationVerdict == .forfeited)
    try await laundered.stage.records.create(grandchild)
    var greatGrandchild = try await Self.followUp(
      laundered.stage,
      from: grandchild,
      configuration: laundered.current,
      seed: 5,
    )
    greatGrandchild.continuation = "h_echoed_2b8"
    #expect(greatGrandchild.continuationVerdict == .forfeited)
  }

  // @use-case:end conversations.followup.an-acknowledged-change-forfeits-the-witness#unit-tests.every-descendant-inherits-the-forfeit

  // @use-case:conversations.followup.an-acknowledged-change-forfeits-the-witness#unit-tests.an-unforced-acknowledgement-forfeits-nothing
  @Test func `an unforced acknowledgement forfeits nothing`() async throws {
    let stage = LaunchChoicesStage()
    let predecessor = try await stage.predecessor(handle: "h_echoed_2b8")
    let transition = BackendTransition(
      predecessor: predecessor.id,
      predecessorFingerprint: "cw-fp-old",
      currentFingerprint: "cw-fp-new",
    )
    var child = try await Self.followUp(
      stage,
      from: predecessor,
      configuration: stage.configuration,
      seed: 2,
      acknowledgement: transition,
    )
    #expect(child.launchFacts?.continuationWitness == .proven)
    #expect(child.launchFacts?.continuationAttempt?.acknowledged == nil)
    child.continuation = "h_echoed_2b8"
    #expect(child.continuationVerdict == .continued)
  }
  // @use-case:end conversations.followup.an-acknowledged-change-forfeits-the-witness#unit-tests.an-unforced-acknowledgement-forfeits-nothing
}

private extension AnAcknowledgedChangeForfeitsTheWitnessTests {
  struct Laundered {
    let stage: LaunchChoicesStage
    let current: Configuration
    let predecessor: DispatchID
    let transition: BackendTransition
    let child: Record
  }

  /// A follow-up bought with an acknowledgement across a real backend change,
  /// under a backend that hands the same handle straight back.
  static func acknowledgedChild() async throws -> Laundered {
    let stage = LaunchChoicesStage()
    let predecessor = try await stage.predecessor(handle: "h_echoed_2b8")
    var row = LaunchChoicesStage.row()
    row.executable = "/changed"
    let current = LaunchChoicesStage(row: row).configuration
    let transition = try BackendTransition(
      predecessor: predecessor.id,
      predecessorFingerprint: #require(predecessor.launchFacts?.backendFingerprint),
      currentFingerprint: backendFingerprinter().fingerprint("c", in: current),
    )
    var child = try await followUp(
      stage,
      from: predecessor,
      configuration: current,
      seed: 2,
      acknowledgement: transition,
    )
    child.continuation = "h_echoed_2b8"
    try await stage.records.create(child)
    return Laundered(
      stage: stage,
      current: current,
      predecessor: predecessor.id,
      transition: transition,
      child: child,
    )
  }

  static func followUp(
    _ stage: LaunchChoicesStage,
    from predecessor: Record,
    configuration: Configuration,
    seed: UInt64,
    acknowledgement: BackendTransition? = nil,
  ) async throws -> Record {
    let next = try await stage.records.followUp(
      predecessor.id,
      request: stage.request(seed: seed, acknowledgement: acknowledgement),
      configuration: configuration,
    )
    var record = try next.request.admittedRecord(
      backend: next.row,
      configuration: configuration,
    )
    record.ending = Ending(state: .succeeded, at: Date())
    return record
  }
}
