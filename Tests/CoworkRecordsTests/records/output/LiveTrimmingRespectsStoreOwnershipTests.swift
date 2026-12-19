import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.output.live-trimming-respects-store-ownership")
struct LiveTrimmingRespectsStoreOwnershipTests {
  // @use-case:records.output.live-trimming-respects-store-ownership#unit-tests.a-preexisting-ledger-cannot-opt-out-of-ownership
  @Test(arguments: [
    false,
    true,
  ])
  func `a preexisting ledger cannot opt out of ownership`(createdByStore: Bool) async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    try await FileRecordStore(root: root.url).create(RecordStage.record(id))
    let ledger = root.url.appending(path: "dispatches/\(id.value)/output.json")
    if createdByStore {
      try await FileOutputStore(root: root.url).append(Data("old".utf8), to: .stdout, of: id)
    } else {
      try Data("{\"dropped\":{}}".utf8).write(to: ledger)
    }
    let before = try Data(contentsOf: ledger)
    let store: any OutputStoring = try FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(liveBytesTotal: 20),
    )
    let prior = try await store.read(.stdout, of: id)
    await #expect(throws: OutputStoreFailure.self) {
      try await store.append(Data(repeating: 120, count: 30), to: .stdout, of: id)
    }
    #expect(try Data(contentsOf: ledger) == before)
    #expect(try await store.read(.stdout, of: id) == prior)
  }

  // @use-case:end records.output.live-trimming-respects-store-ownership#unit-tests.a-preexisting-ledger-cannot-opt-out-of-ownership

  // @use-case:records.output.live-trimming-respects-store-ownership#unit-tests.another-stores-newest-bytes-and-seal-survive-a-global-trim
  @Test(arguments: [
    false,
    true,
  ])
  func `another stores newest bytes and seal survive a global trim`(sealed: Bool) async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let foreign = RecordStage.mint(seed: 1)
    let local = RecordStage.mint(seed: 2)
    try await records.create(RecordStage.record(foreign))
    try await records.create(RecordStage.record(local))
    let first: any OutputStoring = FileOutputStore(root: root.url)
    let second: any OutputStoring = try FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(liveBytesTotal: 20),
    )
    try await first.append(Data("foreign-newest-bytes".utf8), to: .stdout, of: foreign)
    if sealed {
      try await first.seal(foreign)
    }
    let before = try await first.read(.stdout, of: foreign)
    let ledger = root.url.appending(path: "dispatches/\(foreign.value)/output.json")
    let ledgerBefore = try Data(contentsOf: ledger)
    try await second.append(Data(repeating: 1, count: 30), to: .stdout, of: local)
    #expect(try await first.read(.stdout, of: foreign) == before)
    #expect(try Data(contentsOf: ledger) == ledgerBefore)
    #expect(try await second.read(.stdout, of: local).bytes.count == 20)
  }
  // @use-case:end records.output.live-trimming-respects-store-ownership#unit-tests.another-stores-newest-bytes-and-seal-survive-a-global-trim
}
