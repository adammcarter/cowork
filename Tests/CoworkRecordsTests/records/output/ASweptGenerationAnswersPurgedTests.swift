import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.output.a-swept-generation-answers-purged")
struct ASweptGenerationAnswersPurgedTests {
  // @use-case:records.output.a-swept-generation-answers-purged#unit-tests.a-swept-generation-answers-purged-with-generation-deleted
  @Test func `a swept generation answers purged with generation deleted`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let output = try FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(sealedBytesTotal: 1),
    )
    let id = RecordStage.mint(seed: 21)
    try await records.create(RecordStage.record(id))
    try await output.append(Data(repeating: 3, count: 64), to: .stdout, of: id)
    try await output.seal(id)
    #expect(try await output.sweepSealed() == [id])
    let capture = try await output.read(.stdout, of: id)
    let accounting = OutputAccounting(capture, terminal: true)
    #expect(accounting.availability == .purged)
    #expect(accounting.purgeReason == "generation_deleted")
    #expect(capture.bytes.isEmpty)
    #expect(!accounting.isCompleteSuffix)
    #expect(try await records.read(id) != nil, "the record outlives its bytes")
  }

  // @use-case:end records.output.a-swept-generation-answers-purged#unit-tests.a-swept-generation-answers-purged-with-generation-deleted

  // @use-case:records.output.a-swept-generation-answers-purged#unit-tests.five-ways-to-have-no-whole-answer-stay-five-answers
  @Test func `five ways to have no whole answer stay five answers`() {
    let sealedEmpty = CapturedOutput(bytes: Data(), droppedBytes: 0, sealed: true, ending: .eof)
    let truncated = CapturedOutput(
      bytes: Data("tail".utf8),
      droppedBytes: 12,
      sealed: true,
      ending: .eof,
    )
    let purged = CapturedOutput(bytes: Data(), droppedBytes: 0, sealed: true, purged: true)
    let never = CapturedOutput(bytes: Data(), droppedBytes: 0, sealed: false, captured: false)
    let lost = CapturedOutput(bytes: Data("half".utf8), droppedBytes: 0, sealed: false)
    let answers = [sealedEmpty, truncated, purged, never, lost]
      .map { OutputAccounting($0, terminal: true).availability }
    #expect(answers == [.empty, .truncated, .purged, .neverCaptured, .lostToCrash])
    #expect(Set(answers).count == 5)
    #expect(!answers.contains(.available))
  }

  // @use-case:end records.output.a-swept-generation-answers-purged#unit-tests.five-ways-to-have-no-whole-answer-stay-five-answers

  // @use-case:records.output.a-swept-generation-answers-purged#unit-tests.a-record-whose-build-captured-nothing-is-never-called-empty
  @Test func `a record whose build captured nothing is never called empty`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let id = RecordStage.mint(seed: 22)
    try await records.create(RecordStage.record(id))
    let output: any OutputStoring = FileOutputStore(root: root.url)
    let capture = try await output.read(.stdout, of: id)
    #expect(!capture.captured)
    #expect(OutputAccounting(capture, terminal: true).availability == .neverCaptured)
  }

  // @use-case:end records.output.a-swept-generation-answers-purged#unit-tests.a-record-whose-build-captured-nothing-is-never-called-empty

  // @use-case:records.output.a-swept-generation-answers-purged#unit-tests.a-running-channel-with-nothing-in-it-is-not-yet-an-answer
  @Test func `a running channel with nothing in it is not yet an answer`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let id = RecordStage.mint(seed: 23)
    try await records.create(RecordStage.record(id))
    let output: any OutputStoring = FileOutputStore(root: root.url)
    try await output.create(id)
    let accounting = try await OutputAccounting(output.read(.stdout, of: id), terminal: false)
    #expect(accounting.availability == .available)
  }
  // @use-case:end records.output.a-swept-generation-answers-purged#unit-tests.a-running-channel-with-nothing-in-it-is-not-yet-an-answer
}
