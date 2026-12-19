import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

/// A worker that called finish answers with what it declared; the prose the
/// output rule extracted is the answer only when it never did.
@Suite(
  "workers.outcomes.a-worker-that-called-finish-answers-with-its-summary",
  .timeLimit(.minutes(1)),
)
struct AWorkerThatCalledFinishAnswersWithItsSummaryTests {
  // @use-case:workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.the-declared-summary-is-the-answer
  @Test(arguments: Store.allCases)
  func `the declared summary replaces the closing prose as the answer`(
    _ store: Store,
  ) async throws {
    let records = try store.make()
    let id = try await Self.dispatch(in: records, rule: "exit_code", declaring: "tools: a, b")

    try await records.end(id, with: Self.ending(answer: "Done. I listed the tools. Stopping now."))

    #expect(try await records.read(id)?.ending?.answer == "tools: a, b")
    #expect(try await records.read(id)?.ending?.state == .succeeded)
  }

  // @use-case:end workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.the-declared-summary-is-the-answer

  // @use-case:workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.without-finish-the-prose-stands
  @Test(arguments: Store.allCases)
  func `without finish the extracted prose stays the answer`(_ store: Store) async throws {
    let records = try store.make()
    let id = try await Self.dispatch(in: records, rule: "exit_code", declaring: nil)

    try await records.end(id, with: Self.ending(answer: "the prose"))

    #expect(try await records.read(id)?.ending?.answer == "the prose")
  }

  // @use-case:end workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.without-finish-the-prose-stands

  // @use-case:workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.a-declared-result-row-is-weighed-and-answers-with-the-summary
  @Test func `a declared result row is weighed and answers with the summary`() async throws {
    let records: any RecordStoring = MemoryRecordStore()
    let id = try await Self.dispatch(
      in: records,
      rule: "declared_result",
      declaring: "blocked on access",
      outcome: .blocked,
    )

    try await records.end(id, with: Self.ending(answer: "closing words"))

    let ending = try #require(try await records.read(id)?.ending)
    #expect(ending.state == .blocked)
    #expect(ending.answer == "blocked on access")
  }

  // @use-case:end workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.a-declared-result-row-is-weighed-and-answers-with-the-summary

  // @use-case:workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.a-raw-row-gains-the-summary-as-its-answer
  @Test func `a raw row with no extracted answer gains the summary`() async throws {
    let records: any RecordStoring = MemoryRecordStore()
    let id = try await Self.dispatch(in: records, rule: "exit_code", declaring: "colour: teal")

    try await records.end(id, with: Self.ending(answer: nil))

    #expect(try await records.read(id)?.ending?.answer == "colour: teal")
  }

  // @use-case:end workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.a-raw-row-gains-the-summary-as-its-answer

  // @use-case:workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.the-summary-is-kept-exactly
  @Test(arguments: [
    "",
    "quote \" backslash \\ new\nline",
    "\u{00E9}t\u{00E9} \u{1F33F} \u{4E2D}\u{6587}",
  ])
  func `the summary is the answer byte for byte`(_ summary: String) async throws {
    let records: any RecordStoring = MemoryRecordStore()
    let id = try await Self.dispatch(in: records, rule: "exit_code", declaring: summary)

    try await records.end(id, with: Self.ending(answer: "prose"))

    #expect(try await records.read(id)?.ending?.answer == summary)
  }
  // @use-case:end workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#unit-tests.the-summary-is-kept-exactly
}

// MARK: - Helpers

extension AWorkerThatCalledFinishAnswersWithItsSummaryTests {
  /// The two stores that keep an ending: on disk and in memory.
  enum Store: CaseIterable, Sendable {
    case file
    case memory

    func make() throws -> any RecordStoring {
      switch self {
      case .file: try FileRecordStore(root: TemporaryRoot().url)
      case .memory: MemoryRecordStore()
      }
    }
  }
}

private extension AWorkerThatCalledFinishAnswersWithItsSummaryTests {
  static func dispatch(
    in records: any RecordStoring,
    rule: String,
    declaring summary: String?,
    outcome: DispatchState = .succeeded,
  ) async throws -> DispatchID {
    var record = ToolsRig.record
    record.verdictRule = rule
    try await records.create(record)
    if let summary {
      _ = try await records.converse(
        record.id,
        .declare(DeclaredOutcome(outcome: outcome, summary: summary, deliverables: [])),
      )
    }
    return record.id
  }

  static func ending(answer: String?) -> Ending {
    Ending(state: .succeeded, at: Date(), exitStatus: 0, answer: answer)
  }
}
