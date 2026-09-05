import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
struct OutputStoringContractTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }
  }

  @Test(arguments: Adopter.allCases)
  func `bytes append in order per stream and read back exactly`(adopter: Adopter) async throws {
    let stage = try await Stage(adopter, ceilings: .none, dispatches: 1)
    let id = stage.ids[0]
    try await stage.output.append(Data("hello ".utf8), to: .stdout, of: id)
    try await stage.output.append(Data("world".utf8), to: .stdout, of: id)
    try await stage.output.append(Data((0 ... 255).map { UInt8($0) }), to: .stderr, of: id)
    #expect(try await stage.output.read(.stdout, of: id).bytes == Data("hello world".utf8))
    #expect(try await stage.output.read(.stderr, of: id).bytes.count == 256)
    #expect(try await stage.output.read(.stdout, of: id).droppedBytes == 0)
  }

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

  @Test(arguments: Adopter.allCases)
  func `a per-source ceiling keeps the newest bytes and counts the dropped`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(
      adopter,
      ceilings: OutputCeilings(liveBytesPerSource: 10),
      dispatches: 1,
    )
    let id = stage.ids[0]
    try await stage.output.append(Data("0123456789".utf8), to: .stdout, of: id)
    try await stage.output.append(Data("abcdef".utf8), to: .stdout, of: id)
    let out = try await stage.output.read(.stdout, of: id)
    #expect(out.bytes == Data("6789abcdef".utf8))
    #expect(out.droppedBytes == 6)
  }

  @Test(arguments: Adopter.allCases)
  func `a live total ceiling trims the largest live stream and spares sealed ones`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(
      adopter,
      ceilings: OutputCeilings(liveBytesTotal: 20),
      dispatches: 3,
    )
    let (done, small, large) = (stage.ids[0], stage.ids[1], stage.ids[2])
    try await stage.output.append(Data(repeating: 0, count: 50), to: .stdout, of: done)
    try await stage.output.seal(done)
    try await stage.output.append(Data(repeating: 1, count: 5), to: .stdout, of: small)
    try await stage.output.append(Data(repeating: 2, count: 25), to: .stdout, of: large)
    // Trimmed to the ceiling while it was live, sealed at 20, and untouched since.
    #expect(try await stage.output.read(.stdout, of: done).bytes.count == 20)
    #expect(try await stage.output.read(.stdout, of: small).bytes.count == 5)
    #expect(try await stage.output.read(.stdout, of: large).bytes.count == 15)
    #expect(try await stage.output.read(.stdout, of: large).droppedBytes == 10)
  }

  @Test(arguments: Adopter.allCases)
  func `sealing is once, and closes both streams to writes`(adopter: Adopter) async throws {
    let stage = try await Stage(adopter, ceilings: .none, dispatches: 1)
    let id = stage.ids[0]
    try await stage.output.append(Data("a".utf8), to: .stdout, of: id)
    try await stage.output.seal(id)
    #expect(try await stage.output.read(.stderr, of: id).sealed)
    await #expect(throws: OutputStoreFailure.alreadySealed(id)) { try await stage.output.seal(id) }
    await #expect(throws: OutputStoreFailure.alreadySealed(id)) {
      try await stage.output.append(Data("b".utf8), to: .stderr, of: id)
    }
    #expect(try await stage.output.read(.stdout, of: id).bytes == Data("a".utf8))
  }

  @Test(arguments: Adopter.allCases)
  func `sealed bytes count only sealed output, and the sweep removes the oldest to the ceiling`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(
      adopter,
      ceilings: OutputCeilings(sealedBytesTotal: 250),
      dispatches: 5,
    )
    for (index, id) in stage.ids.enumerated() {
      try await stage.output.append(Data(repeating: 0, count: 100), to: .stdout, of: id)
      if index < 4 {
        try await stage.output.seal(id)
      }
    }
    #expect(try await stage.output.sealedBytes() == 400, "the fifth is live and not counted")
    let removed = try await stage.output.sweepSealed()
    #expect(removed == [stage.ids[0], stage.ids[1]])
    #expect(try await stage.output.sealedBytes() == 200)
    #expect(try await stage.output.read(.stdout, of: stage.ids[0]).bytes.isEmpty)
    #expect(try await stage.output.read(.stdout, of: stage.ids[0]).sealed)
    #expect(
      try await stage.output.read(.stdout, of: stage.ids[4]).bytes.count == 100,
      "live output is never swept",
    )
    #expect(try await stage.output.sweepSealed().isEmpty)
  }

  @Test(arguments: Adopter.allCases)
  func `two hundred concurrent appends all arrive`(adopter: Adopter) async throws {
    let stage = try await Stage(adopter, ceilings: .none, dispatches: 1)
    let id = stage.ids[0]
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0 ..< 200 {
        group.addTask { try await stage.output.append(Data("\(index),".utf8), to: .stdout, of: id) }
      }
      try await group.waitForAll()
    }
    let text = try await String(decoding: stage.output.read(.stdout, of: id).bytes, as: UTF8.self)
    #expect(Set(text.split(separator: ",").compactMap { Int($0) }) == Set(0 ..< 200))
  }
}

// MARK: - Helpers

private extension OutputStoringContractTests {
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
          id: id, backend: "b", intent: "Keep output", origin: Origin(session: "s"),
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
