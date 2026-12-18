import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.questions.questions-release-existing-and-new-waits", .timeLimit(.minutes(1)))
struct QuestionsReleaseExistingAndNewWaitsTests {
  // @use-case:conversations.questions.questions-release-existing-and-new-waits#unit-tests.existing-and-new-waits
  @Test func `existing and new waits`() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    let waits = Waits(records: stage.records, questions: service)
    await service.noticeQuestions(with: waits)
    let pending = Task { await waits.wait(for: id, bound: .seconds(5)) }
    _ = try await service.perform(.ask("choose"), for: id)
    #expect(await pending.value == .askedItsCaller(Question(number: 1, text: "choose")))
    #expect(await waits.wait(for: id, bound: .seconds(5)) ==
      .askedItsCaller(Question(number: 1, text: "choose")))
    await stage.settle(id, stage.ending(.failed))
    #expect(await service.question(for: id) == nil)
  }

  // @use-case:end conversations.questions.questions-release-existing-and-new-waits#unit-tests.existing-and-new-waits

  // @use-case:conversations.questions.questions-release-existing-and-new-waits#unit-tests.external-journal-publication-releases-parked-wait
  @Test func `external journal publication releases parked wait`() async throws {
    let records = MockHeldStorage()
    let id = WaitStage.mint()
    try await records.create(WaitStage.record(id))
    let service = conversations(records: records)
    let waits = Waits(records: records, questions: service)
    await records.hold("read")
    let pending = Task { await waits.wait(for: id, bound: .seconds(3)) }
    #expect(await records.until { $0.isHolding })
    await records.release()
    _ = try await records.converse(id, .ask("external"))
    #expect(await pending.value == .askedItsCaller(Question(number: 1, text: "external")))
  }

  // @use-case:end conversations.questions.questions-release-existing-and-new-waits#unit-tests.external-journal-publication-releases-parked-wait

  // @use-case:conversations.questions.questions-release-existing-and-new-waits#unit-tests.many-waiters
  @Test(.soak) func `many waiters`() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    let waits = Waits(records: stage.records, questions: service)
    await service.noticeQuestions(with: waits)
    let pending = Task {
      await withTaskGroup(of: Waited.self) { group in
        for _ in 0 ..< 1000 {
          group.addTask { await waits.wait(for: id, bound: .seconds(10)) }
        }
        var count = 0
        for await result in group {
          if case .askedItsCaller = result {
            count += 1
          }
        }
        return count
      }
    }
    _ = try await service.perform(.ask("everyone"), for: id)
    #expect(await pending.value == 1000)
  }
  // @use-case:end conversations.questions.questions-release-existing-and-new-waits#unit-tests.many-waiters
}
