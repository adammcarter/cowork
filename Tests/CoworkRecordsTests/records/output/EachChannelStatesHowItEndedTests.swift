import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.output.each-channel-states-how-it-ended")
struct EachChannelStatesHowItEndedTests {
  // @use-case:records.output.each-channel-states-how-it-ended#unit-tests.a-channel-states-its-own-ending-in-its-own-words
  @Test(arguments: StreamEnding.allCases)
  func `a channel states its own ending in its own words`(_ ending: StreamEnding) async throws {
    let store = try await stage()
    try await store.output.recordEnding(ending, for: .stdout, of: store.id)
    let stdout = try await store.output.read(.stdout, of: store.id)
    #expect(stdout.ending == ending)
    #expect(stdout.ending?.isCompleteSuffix == (ending == .eof))
    #expect(try await store.output.read(.stderr, of: store.id).ending == nil)
  }

  // @use-case:end records.output.each-channel-states-how-it-ended#unit-tests.a-channel-states-its-own-ending-in-its-own-words

  // @use-case:records.output.each-channel-states-how-it-ended#unit-tests.only-a-clean-end-of-file-makes-the-bytes-a-complete-suffix
  @Test func `only a clean end of file makes the bytes a complete suffix`() async throws {
    let store = try await stage()
    try await store.output.append(Data("said".utf8), to: .stdout, of: store.id)
    try await store.output.recordEnding(.eof, for: .stdout, of: store.id)
    try await store.output.recordEnding(.forcedCutoff, for: .stderr, of: store.id)
    try await store.output.seal(store.id)
    let clean = try await OutputAccounting(store.output.read(.stdout, of: store.id), terminal: true)
    let cut = try await OutputAccounting(store.output.read(.stderr, of: store.id), terminal: true)
    #expect(clean.isCompleteSuffix)
    #expect(!cut.isCompleteSuffix)
    #expect(cut.ending == .forcedCutoff)
  }

  // @use-case:end records.output.each-channel-states-how-it-ended#unit-tests.only-a-clean-end-of-file-makes-the-bytes-a-complete-suffix

  // @use-case:records.output.each-channel-states-how-it-ended#unit-tests.the-first-ending-stands-and-a-sealed-channel-takes-none
  @Test func `the first ending stands and a sealed channel takes none`() async throws {
    let store = try await stage()
    try await store.output.recordEnding(.eof, for: .stdout, of: store.id)
    try await store.output.recordEnding(.readFault, for: .stdout, of: store.id)
    #expect(try await store.output.read(.stdout, of: store.id).ending == .eof)
    try await store.output.seal(store.id)
    await #expect(throws: OutputStoreFailure.alreadySealed(store.id)) {
      try await store.output.recordEnding(.eof, for: .stderr, of: store.id)
    }
  }

  // @use-case:end records.output.each-channel-states-how-it-ended#unit-tests.the-first-ending-stands-and-a-sealed-channel-takes-none

  // @use-case:records.output.each-channel-states-how-it-ended#unit-tests.a-historical-ledger-states-no-ending-rather-than-inventing-one
  @Test func `a historical ledger states no ending rather than inventing one`() async throws {
    let store = try await stage()
    try await store.output.append(Data("old".utf8), to: .stdout, of: store.id)
    try await store.output.seal(store.id)
    let capture = try await store.output.read(.stdout, of: store.id)
    #expect(capture.ending == nil)
    #expect(!OutputAccounting(capture, terminal: true).isCompleteSuffix)
  }
  // @use-case:end records.output.each-channel-states-how-it-ended#unit-tests.a-historical-ledger-states-no-ending-rather-than-inventing-one
}

private extension EachChannelStatesHowItEndedTests {
  struct Stage {
    let root: TemporaryRoot
    let output: any OutputStoring
    let id: DispatchID
  }

  func stage() async throws -> Stage {
    let root = try TemporaryRoot()
    let record = RecordStage.record(RecordStage.mint(seed: UInt64.random(in: 1 ... 10000)))
    try await FileRecordStore(root: root.url).create(record)
    let output: any OutputStoring = FileOutputStore(root: root.url)
    try await output.create(record.id)
    return Stage(root: root, output: output, id: record.id)
  }
}
