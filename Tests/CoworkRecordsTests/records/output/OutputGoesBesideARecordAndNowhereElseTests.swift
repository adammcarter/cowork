import CoworkContract
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
@Suite("records.output.output-goes-beside-a-record-and-nowhere-else")
struct OutputGoesBesideARecordAndNowhereElseTests {
  // @use-case:records.output.output-goes-beside-a-record-and-nowhere-else#unit-tests.foreign-owned-files-cannot-be-read-or-written
  @Test(arguments: [false, true])
  func `foreign owned files cannot be read or written`(writing: Bool) throws {
    let root = try TemporaryRoot()
    let target = root.url.appending(path: "stream")
    try Data("unchanged".utf8).write(to: target)
    let file = try OutputFile(url: target, inspecting: MockForeignFileStatus(at: target.path))

    #expect(throws: (any Error).self) { try file.open(writing: writing) }
    #expect(try Data(contentsOf: target) == Data("unchanged".utf8))
  }

  // @use-case:end records.output.output-goes-beside-a-record-and-nowhere-else#unit-tests.foreign-owned-files-cannot-be-read-or-written

  // @use-case:records.output.output-goes-beside-a-record-and-nowhere-else#unit-tests.a-writer-cannot-append-to-an-inode-replaced-before-inspection
  @Test
  func `a writer cannot append to an inode replaced before inspection`() throws {
    let root = try TemporaryRoot()
    let target = root.url.appending(path: "stream")
    try Data("before".utf8).write(to: target)
    let pinned = try FileHandle(forReadingFrom: target)
    defer { try? pinned.close() }
    let inspecting = try MockInterceptingFileStatus(at: target.path) {
      try AtomicRecordFile(url: target).write(Data("after".utf8))
    }
    let file = OutputFile(url: target, inspecting: inspecting)

    #expect(throws: (any Error).self) { try file.append(Data("must not land".utf8)) }
    #expect(try pinned.readToEnd() == Data("before".utf8))
    #expect(try Data(contentsOf: target) == Data("after".utf8))
  }

  // @use-case:end records.output.output-goes-beside-a-record-and-nowhere-else#unit-tests.a-writer-cannot-append-to-an-inode-replaced-before-inspection

  // @use-case:records.output.output-goes-beside-a-record-and-nowhere-else#unit-tests.a-hostile-stream-cannot-redirect-output-writes
  @Test(arguments: WorkerStream.allCases, ["symlink", "fifo", "hardlink"])
  func `a hostile stream cannot redirect output writes`(stream: WorkerStream, kind: String)
    async throws
  {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    try await FileRecordStore(root: root.url).create(RecordStage.record(id))
    let store: any OutputStoring = FileOutputStore(root: root.url)
    try await store.create(id)
    let target = root.url.appending(path: "dispatches/\(id.value)/\(stream.rawValue).log")
    let victim = root.url.appending(path: "victim")
    try Data("untouched".utf8).write(to: victim)
    var pipe: Int32 = -1
    if kind == "symlink" {
      try FileManager.default.createSymbolicLink(at: target, withDestinationURL: victim)
    } else if kind == "hardlink" {
      try FileManager.default.linkItem(at: victim, to: target)
    } else {
      #expect(mkfifo(target.path, 0o600) == 0)
      pipe = open(target.path, O_RDWR | O_NONBLOCK)
    }
    defer {
      if pipe >= 0 {
        close(pipe)
      }
    }
    await #expect(throws: OutputStoreFailure.self) {
      try await store.append(Data("hostile".utf8), to: stream, of: id)
    }
    await #expect(throws: OutputStoreFailure.self) {
      try await store.read(stream, of: id)
    }
    #expect(try Data(contentsOf: victim) == Data("untouched".utf8))
  }

  // @use-case:end records.output.output-goes-beside-a-record-and-nowhere-else#unit-tests.a-hostile-stream-cannot-redirect-output-writes

  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:records.output.output-goes-beside-a-record-and-nowhere-else#unit-tests.a-stream-never-written-is-empty-and-an-unknown-dispatch-is-refused
  @Test(arguments: Adopter.allCases)
  func `a stream never written is empty, and an unknown dispatch is refused`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(adopter, ceilings: .none, dispatches: 1)
    #expect(try await stage.output.read(.stdout, of: stage.ids[0]) == .empty)
    var random = SeededGenerator(seed: 99)
    let stranger = DispatchID(minting: &random, at: 9)
    await #expect(throws: OutputStoreFailure.noSuchDispatch(stranger)) {
      try await stage.output.append(Data("x".utf8), to: .stdout, of: stranger)
    }
  }
  // @use-case:end records.output.output-goes-beside-a-record-and-nowhere-else#unit-tests.a-stream-never-written-is-empty-and-an-unknown-dispatch-is-refused
}

// MARK: - Helpers

private extension OutputGoesBesideARecordAndNowhereElseTests {
  /// An adopter with `dispatches` records already created, ids in creation order.
  struct Stage {
    let output: any OutputStoring
    let ids: [DispatchID]
    let root: TemporaryRoot?

    init(_ adopter: Adopter, ceilings: OutputCeilings, dispatches: Int) async throws {
      var random = SeededGenerator(seed: 1)
      var ids: [DispatchID] = []
      for index in 0 ..< dispatches {
        ids.append(DispatchID(minting: &random, at: UInt64(index)))
      }
      func record(_ id: DispatchID) -> Record {
        Record(
          id: id,
          backend: "b",
          intent: "Keep output",
          origin: Origin(session: "s"),
          startedAt: Date(timeIntervalSince1970: 1_725_000_000),
        )
      }
      switch adopter {
      case .file:
        let root = try TemporaryRoot()
        let records = FileRecordStore(root: root.url)
        for id in ids {
          try await records.create(record(id))
        }
        output = FileOutputStore(root: root.url, ceilings: ceilings)
        self.root = root
      case .memory:
        let records = MemoryRecordStore()
        for id in ids {
          try await records.create(record(id))
        }
        output = MemoryOutputStore(records: records, ceilings: ceilings)
        root = nil
      }
      self.ids = ids
    }
  }
}
